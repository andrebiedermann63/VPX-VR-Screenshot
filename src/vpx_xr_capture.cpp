// VPX XR Capture Runtime
// ---------------------------------------------------------------------------------------------
// A minimal, headless OpenXR runtime (D3D11 only) that acts as a "virtual headset" with a fixed,
// configurable head pose. It is meant to be activated for a single process through the
// XR_RUNTIME_JSON environment variable, so the system wide OpenXR runtime selection
// (SteamVR, Oculus, Virtual Desktop, WMR, ...) is left untouched.
//
// After a configurable delay, the left eye image submitted by the application is saved as PNG and
// (optionally) the process is terminated. Written for Visual Pinball X 10.8.1 (BGFX build), but it
// only relies on standard OpenXR behavior.
//
// License: MIT
// ---------------------------------------------------------------------------------------------

#ifndef WIN32_LEAN_AND_MEAN
#define WIN32_LEAN_AND_MEAN
#endif
#ifndef NOMINMAX
#define NOMINMAX
#endif
#include <windows.h>
#include <d3d11.h>
#include <d3d11_4.h>
#include <dxgi1_2.h>
#include <wincodec.h>
#include <mfapi.h>
#include <mfidl.h>
#include <mfreadwrite.h>
#include <mferror.h>
#include <codecapi.h>
#include "theora_writer.h"
#include <GL/gl.h>

#define XR_USE_PLATFORM_WIN32
#define XR_USE_GRAPHICS_API_D3D11
#define XR_USE_GRAPHICS_API_OPENGL
#include <openxr/openxr.h>
#include <openxr/openxr_platform.h>
#include <openxr/openxr_loader_negotiation.h>
#include <openxr/openxr_reflection.h>

#include <algorithm>
#include <atomic>
#include <condition_variable>
#include <cmath>
#include <cstdarg>
#include <cstdio>
#include <cstring>
#include <deque>
#include <filesystem>
#include <mutex>
#include <string>
#include <thread>
#include <unordered_map>
#include <vector>

namespace fs = std::filesystem;

// OpenGL (VPX 10.8 through OpenComposite). Only GL 1.1 is exported by opengl32.dll, the rest is loaded at runtime.
#ifndef GL_SRGB8_ALPHA8
#define GL_SRGB8_ALPHA8 0x8C43
#endif
#ifndef GL_RGBA16F
#define GL_RGBA16F 0x881A
#endif
#ifndef GL_HALF_FLOAT
#define GL_HALF_FLOAT 0x140B
#endif
#ifndef GL_TEXTURE_2D_ARRAY
#define GL_TEXTURE_2D_ARRAY 0x8C1A
#endif
#ifndef GL_TEXTURE_BINDING_2D_ARRAY
#define GL_TEXTURE_BINDING_2D_ARRAY 0x8C1D
#endif
#ifndef GL_DEPTH_COMPONENT32F
#define GL_DEPTH_COMPONENT32F 0x8CAC
#endif
#ifndef GL_DEPTH24_STENCIL8
#define GL_DEPTH24_STENCIL8 0x88F0
#endif
#ifndef GL_DEPTH_COMPONENT16
#define GL_DEPTH_COMPONENT16 0x81A5
#endif
#ifndef GL_DEPTH_STENCIL
#define GL_DEPTH_STENCIL 0x84F9
#endif
#ifndef GL_UNSIGNED_INT_24_8
#define GL_UNSIGNED_INT_24_8 0x84FA
#endif
#ifndef GL_TEXTURE_MAX_LEVEL
#define GL_TEXTURE_MAX_LEVEL 0x813D
#endif
#ifndef GL_RGB10_A2
#define GL_RGB10_A2 0x8059
#endif
typedef void(APIENTRY* PFN_glTexImage3D)(GLenum target, GLint level, GLint internalformat, GLsizei width, GLsizei height, GLsizei depth, GLint border,
   GLenum format, GLenum type, const void* pixels);

namespace
{

// =============================================================================================
// Logging
// =============================================================================================

std::mutex g_logMutex;
FILE* g_logFile = nullptr;
std::wstring g_moduleDir;

void Log(const char* fmt, ...)
{
   std::lock_guard<std::mutex> lock(g_logMutex);
   if (g_logFile == nullptr)
   {
      wchar_t buf[MAX_PATH * 2] {};
      DWORD n = GetEnvironmentVariableW(L"VPXCAPTURE_LOG", buf, (DWORD)std::size(buf));
      std::wstring path = (n > 0 && n < std::size(buf)) ? std::wstring(buf) : (g_moduleDir + L"\\vpxcapture.log");
      g_logFile = _wfopen(path.c_str(), L"a");
      if (g_logFile == nullptr)
         return;
   }
   SYSTEMTIME st;
   GetLocalTime(&st);
   fprintf(g_logFile, "%02d:%02d:%02d.%03d [%5lu] ", st.wHour, st.wMinute, st.wSecond, st.wMilliseconds, GetCurrentProcessId());
   va_list args;
   va_start(args, fmt);
   vfprintf(g_logFile, fmt, args);
   va_end(args);
   fputc('\n', g_logFile);
   fflush(g_logFile);
}

std::string Narrow(const std::wstring& w)
{
   if (w.empty())
      return {};
   int len = WideCharToMultiByte(CP_UTF8, 0, w.c_str(), (int)w.size(), nullptr, 0, nullptr, nullptr);
   std::string s(len, '\0');
   WideCharToMultiByte(CP_UTF8, 0, w.c_str(), (int)w.size(), s.data(), len, nullptr, nullptr);
   return s;
}

std::wstring GetEnvW(const wchar_t* name)
{
   wchar_t buf[4096] {};
   DWORD n = GetEnvironmentVariableW(name, buf, (DWORD)std::size(buf));
   if (n == 0 || n >= std::size(buf))
      return {};
   return std::wstring(buf, n);
}

// =============================================================================================
// Configuration (vpxcapture.ini, hot reloaded)
// =============================================================================================

struct Config
{
   // Camera (meters / degrees) in OpenXR stage space: +X right, +Y up, -Z forward.
   // With VPX 'View Offset X/Y' and 'Orientation' at 0, the lockbar of the cabinet is at X=0, Z=0
   // and the cabinet extends toward -Z. Y is the height above the floor.
   float camX = 0.f, camY = 1.65f, camZ = 0.05f;
   float pitchDown = 40.f, yaw = 0.f, roll = 0.f;
   float vFov = 110.f;
   float shiftY = 0.f; // Vertical lens shift (-1..1, fraction of half height), positive moves image content down

   int width = 1280, height = 1920;
   int supersample = 2; // render at N x size, then downscale (sharper, anti-aliased)

   float delay = 20.f;   // seconds after session start before capturing
   bool exitAfter = true;
   bool tune = false;    // Tune mode: capture periodically, never exit, hot reload ini
   float tuneInterval = 2.f;
   float fps = 60.f;
   int srgbMode = 0;     // 0 = write bytes as-is, 1 = force linear->sRGB conversion
   int recenterRequest = 0;   // changed by the Setup window ("Align table now")
   float recenterAt = 3.f;    // seconds after session start to send the VPX 'Align VR view' key (0 = off)
   int recenterScanCode = 0x4C; // keypad 5
   float gameStartAt = 12.f;  // seconds after session start to send the key sequence (0 = off)
   std::wstring keySequence = L"5*4, Enter"; // e.g. insert 4 credits, then start a game
   float afterSequenceWait = 5.f; // seconds to wait after the sequence before capturing
   bool typeless = true; // create swapchain textures with typeless formats (like most runtimes do)
   int keyMethod = 0;    // 0 = window messages, 1 = SendInput (VPX 10.8 / DirectInput)
   std::wstring output;  // output png (picture) or mp4 (video)

   // Video mode: the camera swings around a pivot in front of it while an MP4 is recorded
   bool video = false;
   float videoSeconds = 5.f;
   float videoFps = 30.f;
   float orbitDeg = 15.f;     // camera swings from -OrbitDegrees to +OrbitDegrees around the pivot
   float pivotDist = 0.9f;    // meters from the camera to the pivot (about the playfield centre)
   int videoWidth = 1080, videoHeight = 1620;
   float videoBitrate = 12.f; // Mbit/s (MP4)
   float ogvBitrate = 24.f;   // Mbit/s (Ogg Theora needs about twice the bitrate of H.264 for similar quality)
   bool videoStartGame = false; // false = demo (attract) mode, the key sequence is not sent
   bool videoHardware = true;   // use the graphics card's H.264 encoder if available
   std::wstring videoKeys = L"Up(1.5)"; // sent right before recording when StartGame = 1 (e.g. plunger)
};

std::mutex g_cfgMutex;
Config g_cfg;
std::atomic<bool> g_recenterRequested { false };
std::wstring g_iniPath;
FILETIME g_iniTime {};
ULONGLONG g_lastIniCheck = 0;

float IniFloat(const wchar_t* sec, const wchar_t* key, float def)
{
   wchar_t buf[128] {};
   GetPrivateProfileStringW(sec, key, L"", buf, (DWORD)std::size(buf), g_iniPath.c_str());
   if (buf[0] == 0)
      return def;
   wchar_t* end = nullptr;
   const double v = wcstod(buf, &end);
   return (end == buf) ? def : (float)v;
}

std::wstring IniString(const wchar_t* sec, const wchar_t* key, const std::wstring& def)
{
   wchar_t buf[2048] {};
   GetPrivateProfileStringW(sec, key, L"", buf, (DWORD)std::size(buf), g_iniPath.c_str());
   return buf[0] ? std::wstring(buf) : def;
}

void LoadConfig(bool initial)
{
   Config c;
   std::wstring iniKeyMethod;
   if (!g_iniPath.empty())
   {
      c.camX = IniFloat(L"Camera", L"X", c.camX);
      c.camY = IniFloat(L"Camera", L"Y", c.camY);
      c.camZ = IniFloat(L"Camera", L"Z", c.camZ);
      c.pitchDown = IniFloat(L"Camera", L"PitchDown", c.pitchDown);
      c.yaw = IniFloat(L"Camera", L"Yaw", c.yaw);
      c.roll = IniFloat(L"Camera", L"Roll", c.roll);
      c.vFov = IniFloat(L"Camera", L"VerticalFov", c.vFov);
      c.shiftY = IniFloat(L"Camera", L"ShiftY", c.shiftY);
      c.width = (int)IniFloat(L"Image", L"Width", (float)c.width);
      c.height = (int)IniFloat(L"Image", L"Height", (float)c.height);
      c.supersample = (int)IniFloat(L"Image", L"Supersample", (float)c.supersample);
      c.srgbMode = (int)IniFloat(L"Image", L"ForceSrgbConversion", (float)c.srgbMode);
      c.delay = IniFloat(L"Capture", L"Delay", c.delay);
      c.exitAfter = IniFloat(L"Capture", L"ExitAfterCapture", 1.f) != 0.f;
      c.tune = IniFloat(L"Capture", L"Tune", 0.f) != 0.f;
      c.tuneInterval = IniFloat(L"Capture", L"TuneInterval", c.tuneInterval);
      c.fps = IniFloat(L"Capture", L"Fps", c.fps);
      c.output = IniString(L"Capture", L"Output", L"");
      c.typeless = IniFloat(L"Advanced", L"TypelessTextures", 1.f) != 0.f;
      iniKeyMethod = IniString(L"Advanced", L"KeyMethod", L"");
      c.recenterAt = IniFloat(L"Capture", L"RecenterAt", c.recenterAt);
      c.recenterRequest = (int)IniFloat(L"Capture", L"RecenterRequest", 0.f);
      c.gameStartAt = IniFloat(L"Game", L"StartAt", c.gameStartAt);
      c.keySequence = IniString(L"Game", L"KeySequence", c.keySequence);
      c.afterSequenceWait = IniFloat(L"Game", L"WaitAfterStart", c.afterSequenceWait);
      c.recenterScanCode = (int)IniFloat(L"Advanced", L"RecenterScanCode", (float)c.recenterScanCode);
      c.video = _wcsicmp(IniString(L"Capture", L"Mode", L"picture").c_str(), L"video") == 0;
      c.videoSeconds = IniFloat(L"Video", L"Seconds", c.videoSeconds);
      c.videoFps = IniFloat(L"Video", L"Fps", c.videoFps);
      c.orbitDeg = IniFloat(L"Video", L"OrbitDegrees", c.orbitDeg);
      c.pivotDist = IniFloat(L"Video", L"PivotDistance", c.pivotDist);
      c.videoWidth = (int)IniFloat(L"Video", L"Width", (float)c.videoWidth);
      c.videoHeight = (int)IniFloat(L"Video", L"Height", (float)c.videoHeight);
      c.videoBitrate = IniFloat(L"Video", L"BitrateMbps", c.videoBitrate);
      c.ogvBitrate = IniFloat(L"Video", L"OgvBitrateMbps", c.ogvBitrate);
      c.videoStartGame = IniFloat(L"Video", L"StartGame", 0.f) != 0.f;
      c.videoHardware = IniFloat(L"Video", L"HardwareEncoder", 1.f) != 0.f;
      wchar_t keysBuf[512] {};
      GetPrivateProfileStringW(L"Video", L"KeysAtStart", L"Up(1.5)", keysBuf, (DWORD)std::size(keysBuf), g_iniPath.c_str());
      c.videoKeys = keysBuf; // may be empty on purpose
   }
   if (auto v = GetEnvW(L"VPXCAPTURE_MODE"); !v.empty())
      c.video = _wcsicmp(v.c_str(), L"video") == 0;
   // Environment overrides (used by the batch script)
   if (auto v = GetEnvW(L"VPXCAPTURE_OUT"); !v.empty())
      c.output = v;
   if (auto v = GetEnvW(L"VPXCAPTURE_DELAY"); !v.empty())
      c.delay = (float)_wtof(v.c_str());
   if (auto v = GetEnvW(L"VPXCAPTURE_TUNE"); !v.empty())
      c.tune = _wtoi(v.c_str()) != 0;
   if (auto v = GetEnvW(L"VPXCAPTURE_EXIT"); !v.empty())
      c.exitAfter = _wtoi(v.c_str()) != 0;
   // Key method: a value in the ini wins over the batch script's choice (environment)
   {
      std::wstring km = iniKeyMethod;
      if (km.empty())
         km = GetEnvW(L"VPXCAPTURE_KEYMETHOD");
      c.keyMethod = (_wcsicmp(km.c_str(), L"sendinput") == 0) ? 1 : 0;
   }
   if (auto v = GetEnvW(L"VPXCAPTURE_RECENTER"); !v.empty())
      c.recenterAt = (float)_wtof(v.c_str());
   if (auto v = GetEnvW(L"VPXCAPTURE_GAMESTART"); !v.empty())
      c.gameStartAt = (float)_wtof(v.c_str());
   if (c.output.empty())
      c.output = g_moduleDir + L"\\capture.png";
   if (c.tune)
      c.video = false; // the live preview (tune mode) always writes pictures
   if (c.video)
   {
      c.videoSeconds = std::clamp(c.videoSeconds, 1.f, 60.f);
      c.videoFps = std::clamp(c.videoFps, 10.f, 60.f);
      c.orbitDeg = std::clamp(c.orbitDeg, 0.f, 90.f);
      c.pivotDist = std::clamp(c.pivotDist, 0.f, 5.f);
      c.videoBitrate = std::clamp(c.videoBitrate, 1.f, 100.f);
      c.ogvBitrate = std::clamp(c.ogvBitrate, 1.f, 100.f);
      c.width = std::clamp(c.videoWidth, 64, 4096) & ~1;
      c.height = std::clamp(c.videoHeight, 64, 4096) & ~1;
      c.supersample = 1;
      c.fps = c.videoFps;
      if (!c.videoStartGame)
         c.gameStartAt = 0.f;
      // The file extension decides the format: .ogv = Ogg Theora, everything else = MP4 (H.264)
      const std::filesystem::path out(c.output);
      if (_wcsicmp(out.extension().c_str(), L".mp4") != 0 && _wcsicmp(out.extension().c_str(), L".ogv") != 0)
         c.output = std::filesystem::path(out).replace_extension(L".mp4").wstring();
   }

   c.width = std::clamp(c.width, 64, 8192);
   c.height = std::clamp(c.height, 64, 8192);
   c.supersample = std::clamp(c.supersample, 1, 4);
   while (c.supersample > 1 && (c.width * c.supersample > 8192 || c.height * c.supersample > 8192))
      c.supersample--;
   c.vFov = std::clamp(c.vFov, 10.f, 170.f);
   c.fps = std::clamp(c.fps, 10.f, 240.f);
   c.tuneInterval = std::max(c.tuneInterval, 0.5f);

   std::lock_guard<std::mutex> lock(g_cfgMutex);
   if (!initial && (c.width != g_cfg.width || c.height != g_cfg.height || c.supersample != g_cfg.supersample))
   {
      Log("Image size / supersample change requires a restart of VPX, keeping %dx%d x%d", g_cfg.width, g_cfg.height, g_cfg.supersample);
      c.width = g_cfg.width;
      c.height = g_cfg.height;
      c.supersample = g_cfg.supersample;
   }
   if (!initial && c.recenterRequest != g_cfg.recenterRequest)
      g_recenterRequested = true;
   g_cfg = c;
   Log("Config %s: cam=(%.3f, %.3f, %.3f) pitchDown=%.1f yaw=%.1f roll=%.1f vfov=%.1f shiftY=%.2f size=%dx%d x%d delay=%.1f tune=%d out=%s", initial ? "loaded" : "reloaded",
      c.camX, c.camY, c.camZ, c.pitchDown, c.yaw, c.roll, c.vFov, c.shiftY, c.width, c.height, c.supersample, c.delay, (int)c.tune, Narrow(c.output).c_str());
   if (c.video)
      Log("Video mode: %.1f s at %.0f fps, orbit +-%.1f deg around a pivot %.2f m ahead, %.0f Mbit/s, %s", c.videoSeconds, c.videoFps, c.orbitDeg, c.pivotDist, c.videoBitrate,
         c.videoStartGame ? "game started" : "demo mode");
}

void MaybeReloadConfig()
{
   const ULONGLONG now = GetTickCount64();
   if (now - g_lastIniCheck < 500 || g_iniPath.empty())
      return;
   g_lastIniCheck = now;
   WIN32_FILE_ATTRIBUTE_DATA attr;
   if (!GetFileAttributesExW(g_iniPath.c_str(), GetFileExInfoStandard, &attr))
      return;
   if (CompareFileTime(&attr.ftLastWriteTime, &g_iniTime) != 0)
   {
      g_iniTime = attr.ftLastWriteTime;
      LoadConfig(false);
   }
}

Config GetConfig()
{
   std::lock_guard<std::mutex> lock(g_cfgMutex);
   return g_cfg;
}

// =============================================================================================
// Math
// =============================================================================================

constexpr float kDegToRad = 3.14159265358979323846f / 180.f;

XrQuaternionf QMul(const XrQuaternionf& a, const XrQuaternionf& b)
{
   return { a.w * b.x + a.x * b.w + a.y * b.z - a.z * b.y, a.w * b.y - a.x * b.z + a.y * b.w + a.z * b.x, a.w * b.z + a.x * b.y - a.y * b.x + a.z * b.w,
      a.w * b.w - a.x * b.x - a.y * b.y - a.z * b.z };
}
XrQuaternionf QConj(const XrQuaternionf& q) { return { -q.x, -q.y, -q.z, q.w }; }
XrQuaternionf QAxis(float x, float y, float z, float angleRad)
{
   const float s = sinf(angleRad * 0.5f);
   return { x * s, y * s, z * s, cosf(angleRad * 0.5f) };
}
XrVector3f QRotate(const XrQuaternionf& q, const XrVector3f& v)
{
   const XrQuaternionf p { v.x, v.y, v.z, 0.f };
   const XrQuaternionf r = QMul(QMul(q, p), QConj(q));
   return { r.x, r.y, r.z };
}
XrPosef PIdentity() { return { { 0.f, 0.f, 0.f, 1.f }, { 0.f, 0.f, 0.f } }; }
// Returns a * b (b expressed in a's frame)
XrPosef PMul(const XrPosef& a, const XrPosef& b)
{
   XrPosef r;
   r.orientation = QMul(a.orientation, b.orientation);
   const XrVector3f p = QRotate(a.orientation, b.position);
   r.position = { a.position.x + p.x, a.position.y + p.y, a.position.z + p.z };
   return r;
}
XrPosef PInv(const XrPosef& a)
{
   XrPosef r;
   r.orientation = QConj(a.orientation);
   const XrVector3f p = QRotate(r.orientation, a.position);
   r.position = { -p.x, -p.y, -p.z };
   return r;
}

// While VPX aligns the table to the head ('Align VR view'), a neutral pose is reported so that the
// table always ends up at the same place; X/Z/Yaw/Roll then act as offsets from that aligned view.
std::atomic<ULONGLONG> g_neutralUntil { 0 };

// Video orbit: armed after the table was aligned (camera waits at -OrbitDegrees), then the angle follows
// the display time of the recorded frames: -A*cos(pi*u), u = 0..1 over the video (smooth start and stop).
std::atomic<bool> g_orbitArmed { false };
std::atomic<int64_t> g_videoStart { 0 }; // XrTime of the first video frame, 0 = not started

float OrbitAngle(const Config& c, XrTime t)
{
   if (!c.video || !g_orbitArmed.load())
      return 0.f;
   const int64_t start = g_videoStart.load();
   double u = 0.0;
   if (start != 0 && t > start)
      u = std::min(1.0, (double)(t - start) / 1e9 / (double)c.videoSeconds);
   return (float)(-c.orbitDeg * cos(3.14159265358979323846 * u));
}

XrPosef HeadPose(const Config& cfgIn, XrTime t = 0)
{
   Config c = cfgIn;
   float orbit = OrbitAngle(c, t);
   if (GetTickCount64() < g_neutralUntil.load())
   {
      c.camX = 0.f;
      c.camZ = 0.f;
      c.yaw = 0.f;
      c.roll = 0.f;
      orbit = 0.f;
   }
   // yaw around +Y, then pitch around +X (negative = looking down), then roll around -Z
   const XrQuaternionf qYaw = QAxis(0.f, 1.f, 0.f, c.yaw * kDegToRad);
   const XrQuaternionf qPitch = QAxis(1.f, 0.f, 0.f, -c.pitchDown * kDegToRad);
   const XrQuaternionf qRoll = QAxis(0.f, 0.f, 1.f, -c.roll * kDegToRad);
   XrPosef p;
   p.orientation = QMul(QMul(qYaw, qPitch), qRoll);
   p.position = { c.camX, c.camY, c.camZ };
   if (orbit != 0.f)
   {
      // Rotate the camera around a vertical axis through the pivot (a point PivotDistance ahead of the camera)
      const XrVector3f fwd = QRotate(p.orientation, { 0.f, 0.f, -1.f });
      const XrVector3f pivot { p.position.x + fwd.x * c.pivotDist, p.position.y + fwd.y * c.pivotDist, p.position.z + fwd.z * c.pivotDist };
      const XrQuaternionf qOrbit = QAxis(0.f, 1.f, 0.f, orbit * kDegToRad);
      const XrVector3f rel = QRotate(qOrbit, { p.position.x - pivot.x, p.position.y - pivot.y, p.position.z - pivot.z });
      p.position = { pivot.x + rel.x, pivot.y + rel.y, pivot.z + rel.z };
      p.orientation = QMul(qOrbit, p.orientation);
   }
   return p;
}

XrFovf HeadFov(const Config& c)
{
   const float tanV = tanf(0.5f * c.vFov * kDegToRad);
   const float tanH = tanV * (float)c.width / (float)c.height;
   const float shift = std::clamp(c.shiftY, -0.95f, 0.95f) * tanV;
   XrFovf f;
   f.angleLeft = -atanf(tanH);
   f.angleRight = atanf(tanH);
   f.angleUp = atanf(tanV + shift);
   f.angleDown = -atanf(tanV - shift);
   return f;
}

// =============================================================================================
// Time
// =============================================================================================

LARGE_INTEGER g_qpcFreq {};

XrTime QpcToXrTime(LONGLONG qpc) { return (XrTime)((double)qpc * 1e9 / (double)g_qpcFreq.QuadPart); }
LONGLONG XrTimeToQpc(XrTime t) { return (LONGLONG)((double)t * (double)g_qpcFreq.QuadPart / 1e9); }
XrTime NowXrTime()
{
   LARGE_INTEGER now;
   QueryPerformanceCounter(&now);
   return QpcToXrTime(now.QuadPart);
}

// =============================================================================================
// Runtime objects
// =============================================================================================

constexpr XrSystemId kSystemId = 1;

struct Instance
{
   bool exists = false;
   std::vector<std::string> paths; // XrPath = index + 1
   std::deque<XrEventDataBuffer> events;
};

struct Swapchain
{
   XrSwapchainCreateInfo info {};
   D3D11_TEXTURE2D_DESC desc {};
   std::vector<ID3D11Texture2D*> images; // D3D11
   bool gl = false;
   GLenum glTarget = 0;
   std::vector<GLuint> glImages;         // OpenGL
   uint32_t Count() const { return gl ? (uint32_t)glImages.size() : (uint32_t)images.size(); }
   uint32_t nextAcquire = 0;
   std::deque<uint32_t> acquired;
   int lastReleased = -1;
};

enum class SpaceKind
{
   Local,
   Stage,
   View,
   Action
};
struct Space
{
   SpaceKind kind;
   XrPosef poseInRef;
};

class VideoEncoder;

struct Session
{
   ID3D11Device* device = nullptr;
   ID3D11DeviceContext* context = nullptr;
   bool gl = false;
   HDC hdc = nullptr;
   HGLRC hglrc = nullptr;
   XrSessionState state = XR_SESSION_STATE_UNKNOWN;
   bool running = false;
   XrTime beginTime = 0;
   XrTime nextFrameTime = 0;
   uint64_t frameIndex = 0;
   std::vector<Swapchain*> swapchains;
   std::vector<Space*> spaces;

   // Capture bookkeeping
   bool recentered = false;
   bool sequenceSent = false;
   bool captured = false;
   XrTime lastTuneCapture = 0;
   bool pending = false;
   uint64_t pendingFrame = 0;
   Swapchain* pendingSwapchain = nullptr;
   int pendingImage = -1;
   uint32_t pendingArrayIndex = 0;
   XrRect2Di pendingRect {};
   ID3D11Texture2D* staging = nullptr; // reused readback texture (D3D11)

   // Video recording
   struct VideoGrab
   {
      uint64_t frame;
      Swapchain* swapchain;
      int image;
      uint32_t arrayIndex;
      XrRect2Di rect;
      double time; // seconds since the start of the video (display time)
   };
   bool videoStarted = false;
   bool videoKeysSent = false;
   bool videoScheduled = false; // all frames of the video are scheduled
   std::deque<VideoGrab> videoPending;
   VideoEncoder* encoder = nullptr;
};

std::recursive_mutex g_mutex;
Instance g_instance;
Session* g_session = nullptr;

XrInstance InstanceHandle() { return reinterpret_cast<XrInstance>(&g_instance); }

void PushSessionState(Session* s, XrSessionState state)
{
   s->state = state;
   XrEventDataBuffer buf {};
   auto* ev = reinterpret_cast<XrEventDataSessionStateChanged*>(&buf);
   ev->type = XR_TYPE_EVENT_DATA_SESSION_STATE_CHANGED;
   ev->next = nullptr;
   ev->session = reinterpret_cast<XrSession>(s);
   ev->state = state;
   ev->time = NowXrTime();
   g_instance.events.push_back(buf);
}

template <typename T> XrResult TwoCall(uint32_t capacity, uint32_t* countOutput, T* out, const std::vector<T>& src)
{
   if (countOutput == nullptr)
      return XR_ERROR_VALIDATION_FAILURE;
   *countOutput = (uint32_t)src.size();
   if (capacity == 0)
      return XR_SUCCESS;
   if (capacity < src.size() || out == nullptr)
      return XR_ERROR_SIZE_INSUFFICIENT;
   for (size_t i = 0; i < src.size(); i++)
      out[i] = src[i];
   return XR_SUCCESS;
}

const XrBaseInStructure* FindInChain(const void* next, XrStructureType type)
{
   auto* p = reinterpret_cast<const XrBaseInStructure*>(next);
   while (p)
   {
      if (p->type == type)
         return p;
      p = p->next;
   }
   return nullptr;
}

struct ExtensionDef
{
   const char* name;
   uint32_t version;
};
const ExtensionDef kExtensions[] = {
   { XR_KHR_D3D11_ENABLE_EXTENSION_NAME, XR_KHR_D3D11_enable_SPEC_VERSION },
   { XR_KHR_WIN32_CONVERT_PERFORMANCE_COUNTER_TIME_EXTENSION_NAME, XR_KHR_win32_convert_performance_counter_time_SPEC_VERSION },
   { XR_KHR_COMPOSITION_LAYER_DEPTH_EXTENSION_NAME, XR_KHR_composition_layer_depth_SPEC_VERSION },
   { XR_KHR_OPENGL_ENABLE_EXTENSION_NAME, XR_KHR_opengl_enable_SPEC_VERSION },
};

// =============================================================================================
// 'Align VR view' key (VPX default: keypad 5), posted to the VPX windows of this process
// =============================================================================================

// Only windows of THIS process (VPX) are ever used: a search by title alone could hit e.g. an Explorer
// window showing a folder with the same name.
BOOL CALLBACK CollectProcessWindows(HWND hwnd, LPARAM param)
{
   DWORD pid = 0;
   GetWindowThreadProcessId(hwnd, &pid);
   if (pid == GetCurrentProcessId() && IsWindowVisible(hwnd) && GetWindowTextLengthW(hwnd) > 0)
      reinterpret_cast<std::vector<HWND>*>(param)->push_back(hwnd);
   return TRUE;
}

std::string WindowTitle(HWND hwnd)
{
   if (hwnd == nullptr)
      return "(none)";
   wchar_t buf[256] {};
   GetWindowTextW(hwnd, buf, (int)std::size(buf));
   return Narrow(buf);
}

std::string DescribeWindow(HWND hwnd)
{
   if (hwnd == nullptr)
      return "(none)";
   DWORD pid = 0;
   GetWindowThreadProcessId(hwnd, &pid);
   char buf[400];
   snprintf(buf, sizeof(buf), "'%s' (pid %lu%s)", WindowTitle(hwnd).c_str(), (unsigned long)pid, pid == GetCurrentProcessId() ? ", VPX" : "");
   return buf;
}

// Key input method: 'post' = window messages (VPX 10.8.1 / SDL), 'sendinput' = synthetic hardware keys
// (needed for VPX 10.8 which reads the keyboard with DirectInput; requires the keyboard focus)
bool UseSendInput()
{
   return GetConfig().keyMethod == 1;
}

void PostKey(const std::vector<HWND>& windows, int scanCode, bool down)
{
   const bool extended = (scanCode & 0xE000) == 0xE000;
   const UINT sc = (UINT)(scanCode & 0xFF);
   if (UseSendInput())
   {
      INPUT in {};
      in.type = INPUT_KEYBOARD;
      in.ki.wScan = (WORD)sc;
      in.ki.dwFlags = KEYEVENTF_SCANCODE | (extended ? KEYEVENTF_EXTENDEDKEY : 0) | (down ? 0 : KEYEVENTF_KEYUP);
      SendInput(1, &in, sizeof(INPUT));
      return;
   }
   UINT vk = MapVirtualKeyW(extended ? (0xE000 | sc) : sc, MAPVK_VSC_TO_VK_EX);
   if (sc == 0x4C && !extended)
      vk = VK_NUMPAD5;
   LPARAM lp = 1 | ((LPARAM)sc << 16) | (extended ? (1LL << 24) : 0);
   if (!down)
      lp |= (1LL << 30) | (1LL << 31);
   for (HWND w : windows)
      PostMessageW(w, down ? WM_KEYDOWN : WM_KEYUP, (WPARAM)vk, lp);
}

std::vector<HWND> TargetWindows()
{
   std::vector<HWND> windows;
   EnumWindows(CollectProcessWindows, reinterpret_cast<LPARAM>(&windows));
   const HWND fg = GetForegroundWindow();
   if (std::find(windows.begin(), windows.end(), fg) != windows.end())
      windows = { fg };
   return windows;
}

// The VPX table window: 'Visual Pinball Player' if present, otherwise the largest visible, not minimized
// window of this process (the editor of VPX 10.8 is started minimized with -minimized).
HWND MainVpxWindow()
{
   std::vector<HWND> windows;
   EnumWindows(CollectProcessWindows, reinterpret_cast<LPARAM>(&windows));
   for (HWND w : windows)
      if (!IsIconic(w) && WindowTitle(w).rfind("Visual Pinball Player", 0) == 0)
         return w;
   HWND best = nullptr;
   LONG bestArea = -1;
   for (HWND w : windows)
   {
      RECT r;
      if (IsIconic(w) || !GetWindowRect(w, &r))
         continue;
      const LONG area = (r.right - r.left) * (r.bottom - r.top);
      if (area > bestArea)
      {
         bestArea = area;
         best = w;
      }
   }
   return best;
}

void ClickWindowCenter(HWND target)
{
   RECT r;
   if (!GetWindowRect(target, &r))
      return;
   const int cx = (r.left + r.right) / 2, cy = (r.top + r.bottom) / 2;
   const int vx = GetSystemMetrics(SM_XVIRTUALSCREEN), vy = GetSystemMetrics(SM_YVIRTUALSCREEN);
   const int vw = std::max(1, GetSystemMetrics(SM_CXVIRTUALSCREEN)), vh = std::max(1, GetSystemMetrics(SM_CYVIRTUALSCREEN));
   INPUT in[3] {};
   in[0].type = INPUT_MOUSE;
   in[0].mi.dx = (LONG)(((cx - vx) * 65535LL) / (vw - 1 > 0 ? vw - 1 : 1));
   in[0].mi.dy = (LONG)(((cy - vy) * 65535LL) / (vh - 1 > 0 ? vh - 1 : 1));
   in[0].mi.dwFlags = MOUSEEVENTF_MOVE | MOUSEEVENTF_ABSOLUTE | MOUSEEVENTF_VIRTUALDESK;
   in[1].type = INPUT_MOUSE;
   in[1].mi.dwFlags = MOUSEEVENTF_LEFTDOWN;
   in[2].type = INPUT_MOUSE;
   in[2].mi.dwFlags = MOUSEEVENTF_LEFTUP;
   SendInput(3, in, sizeof(INPUT));
}

void ForegroundAttempt(HWND target)
{
   // Tap ALT: lifts the foreground lock of Windows
   keybd_event(VK_MENU, 0, KEYEVENTF_EXTENDEDKEY, 0);
   keybd_event(VK_MENU, 0, KEYEVENTF_EXTENDEDKEY | KEYEVENTF_KEYUP, 0);
   const HWND fg = GetForegroundWindow();
   const DWORD fgThread = fg ? GetWindowThreadProcessId(fg, nullptr) : 0;
   const DWORD myThread = GetCurrentThreadId();
   const bool attached = fgThread && fgThread != myThread && AttachThreadInput(fgThread, myThread, TRUE);
   if (IsIconic(target))
      ShowWindow(target, SW_RESTORE);
   BringWindowToTop(target);
   SetForegroundWindow(target);
   SetFocus(target);
   if (attached)
      AttachThreadInput(fgThread, myThread, FALSE);
}

// Windows may report a window as foreground although it does not receive keys yet. Procedure that proved
// reliable: ALT tap, AttachThreadInput, BringWindowToTop/SetForegroundWindow/SetFocus, a real mouse click
// in the middle of the window (optional), then check that the focus holds for holdMs.
bool ForceForeground(HWND target, bool click, DWORD holdMs)
{
   if (target == nullptr || !IsWindow(target))
      return false;
   for (int attempt = 0; attempt < 3; attempt++)
   {
      if (GetForegroundWindow() != target)
         ForegroundAttempt(target);
      if (click)
      {
         Sleep(50);
         ClickWindowCenter(target);
      }
      if (holdMs == 0)
         return GetForegroundWindow() == target;
      const ULONGLONG start = GetTickCount64();
      bool held = true;
      while (GetTickCount64() - start < holdMs)
      {
         if (GetForegroundWindow() != target)
         {
            held = false;
            break;
         }
         Sleep(50);
      }
      if (held)
         return true;
      Log("Focus lost to %s, retrying (%d)", DescribeWindow(GetForegroundWindow()).c_str(), attempt + 1);
   }
   return GetForegroundWindow() == target;
}

// Gives VPX the focus; returns the window to restore afterwards (nullptr if nothing to restore)
HWND FocusVpx()
{
   const HWND prev = GetForegroundWindow();
   const HWND vpx = MainVpxWindow();
   if (prev != nullptr && prev == vpx)
   {
      Log("Focus: VPX window %s already has the focus", DescribeWindow(vpx).c_str());
      return nullptr;
   }
   Log("Focus: foreground is %s, switching to %s", DescribeWindow(prev).c_str(), DescribeWindow(vpx).c_str());
   const bool ok = ForceForeground(vpx, true, 2500);
   Log("Focus VPX window for key input: %s (foreground now %s)", ok ? "ok" : "FAILED (keys may be ignored)", DescribeWindow(GetForegroundWindow()).c_str());
   Sleep(150);
   DWORD pid = 0;
   if (prev)
      GetWindowThreadProcessId(prev, &pid);
   return pid == GetCurrentProcessId() ? nullptr : prev;
}

void RestoreFocus(HWND prev)
{
   if (prev && IsWindow(prev))
   {
      ForceForeground(prev, false, 0);
      Log("Focus restored to %s", DescribeWindow(GetForegroundWindow()).c_str());
   }
}

// Key names for the key sequence (scancodes, set 1)
int KeyNameToScanCode(std::wstring name)
{
   for (auto& ch : name)
      ch = (wchar_t)towlower(ch);
   if (name.size() == 1)
   {
      const wchar_t ch = name[0];
      if (ch >= L'1' && ch <= L'9')
         return 0x02 + (ch - L'1');
      if (ch == L'0')
         return 0x0B;
      static const int rows[3] = { 0x10, 0x1E, 0x2C };
      const char* lines[3] = { "qwertyuiop", "asdfghjkl", "zxcvbnm" };
      for (int r = 0; r < 3; r++)
         for (int i = 0; lines[r][i]; i++)
            if (ch == (wchar_t)lines[r][i])
               return rows[r] + i;
   }
   struct Named
   {
      const wchar_t* n;
      int sc;
   };
   static const Named named[] = { { L"enter", 0x1C }, { L"return", 0x1C }, { L"space", 0x39 }, { L"esc", 0x01 }, { L"tab", 0x0F }, { L"lshift", 0x2A },
      { L"rshift", 0x36 }, { L"lctrl", 0x1D }, { L"rctrl", 0xE01D }, { L"numpadenter", 0xE01C }, { L"numpad0", 0x52 }, { L"numpad1", 0x4F }, { L"numpad2", 0x50 },
      { L"numpad3", 0x51 }, { L"numpad4", 0x4B }, { L"numpad5", 0x4C }, { L"numpad6", 0x4D }, { L"numpad7", 0x47 }, { L"numpad8", 0x48 }, { L"numpad9", 0x49 },
      { L"f1", 0x3B }, { L"f2", 0x3C }, { L"f3", 0x3D }, { L"f4", 0x3E }, { L"f5", 0x3F }, { L"f6", 0x40 }, { L"f7", 0x41 }, { L"f8", 0x42 }, { L"f9", 0x43 },
      { L"f10", 0x44 }, { L"home", 0xE047 }, { L"end", 0xE04F }, { L"pageup", 0xE049 }, { L"pagedown", 0xE051 },
      { L"up", 0xE048 }, { L"down", 0xE050 }, { L"left", 0xE04B }, { L"right", 0xE04D }, { L"insert", 0xE052 }, { L"delete", 0xE053 },
      { L"lalt", 0x38 }, { L"ralt", 0xE038 }, { L"backspace", 0x0E }, { L"f11", 0x57 }, { L"f12", 0x58 } };
   for (const auto& k : named)
      if (name == k.n)
         return k.sc;
   if (name.rfind(L"sc:", 0) == 0)
      return (int)wcstol(name.c_str() + 3, nullptr, 0);
   return -1;
}

std::wstring Trim(const std::wstring& s)
{
   const size_t a = s.find_first_not_of(L" \t");
   if (a == std::wstring::npos)
      return {};
   const size_t b = s.find_last_not_of(L" \t");
   return s.substr(a, b - a + 1);
}

std::atomic<ULONGLONG> g_sequenceDoneAt { 0 };

// Sequence syntax: comma separated steps. 'key', 'key*N' (press N times), 'key(sec)' (hold the key
// for sec seconds, e.g. to pull the plunger) or 'wait:seconds'.
// Example: "5*4, Enter"   or   "5*4, Enter, wait:3, Up(1.5)"
void TriggerKeySequence(const std::wstring& sequence)
{
   g_sequenceDoneAt = 0;
   std::thread([sequence]() {
      const HWND prev = FocusVpx();
      size_t pos = 0;
      int presses = 0;
      while (pos <= sequence.size())
      {
         size_t comma = sequence.find(L',', pos);
         if (comma == std::wstring::npos)
            comma = sequence.size();
         std::wstring step = Trim(sequence.substr(pos, comma - pos));
         pos = comma + 1;
         if (step.empty())
            continue;
         std::wstring lower = step;
         for (auto& ch : lower)
            ch = (wchar_t)towlower(ch);
         if (lower.rfind(L"wait:", 0) == 0)
         {
            Sleep((DWORD)(_wtof(step.c_str() + 5) * 1000.0));
            continue;
         }
         int count = 1;
         const size_t star = step.find(L'*');
         if (star != std::wstring::npos)
         {
            count = std::clamp(_wtoi(step.c_str() + star + 1), 1, 50);
            step = Trim(step.substr(0, star));
         }
         // Optional hold time: key(1.5)
         DWORD holdMs = 200;
         const size_t paren = step.find(L'(');
         if (paren != std::wstring::npos)
         {
            const double sec = _wtof(step.c_str() + paren + 1);
            if (sec > 0.0)
               holdMs = (DWORD)std::clamp(sec * 1000.0, 50.0, 30000.0);
            step = Trim(step.substr(0, paren));
         }
         const int sc = KeyNameToScanCode(step);
         if (sc < 0)
         {
            Log("Key sequence: unknown key '%s'", Narrow(step).c_str());
            continue;
         }
         for (int i = 0; i < count; i++)
         {
            const std::vector<HWND> windows = TargetWindows();
            PostKey(windows, sc, true);
            Sleep(holdMs);
            PostKey(windows, sc, false);
            Sleep(500);
            presses++;
         }
      }
      Sleep(200);
      RestoreFocus(prev);
      Log("Key sequence '%s' sent (%d key presses)", Narrow(sequence).c_str(), presses);
      g_sequenceDoneAt = GetTickCount64();
   }).detach();
}

std::atomic<bool> g_recenterInFlight { false };

void TriggerRecenter(int scanCode)
{
   if (g_recenterInFlight.exchange(true))
      return;
   g_neutralUntil = GetTickCount64() + 60000; // neutral pose until the key has been processed (see below)
   std::thread([scanCode]() {
      Sleep(300); // let a few frames with the neutral pose go through first
      const HWND prev = FocusVpx();
      const std::vector<HWND> windows = TargetWindows();
      PostKey(windows, scanCode, true);
      Sleep(120);
      PostKey(windows, scanCode, false);
      Sleep(300);
      RestoreFocus(prev);
      // Keep the neutral pose a bit longer: VPX may apply the alignment a few frames later (slow first frames)
      g_neutralUntil = GetTickCount64() + 1500;
      g_recenterInFlight = false;
      Log("Align VR view key (scancode 0x%02X) sent to %u window(s)", scanCode, (unsigned)windows.size());
   }).detach();
}

// =============================================================================================
// PNG capture
// =============================================================================================

inline float HalfToFloat(uint16_t h)
{
   const uint32_t sign = (h & 0x8000u) << 16;
   uint32_t exp = (h >> 10) & 0x1F;
   uint32_t mant = h & 0x3FF;
   uint32_t bits;
   if (exp == 0)
   {
      if (mant == 0)
         bits = sign;
      else
      {
         exp = 127 - 15 + 1;
         while ((mant & 0x400) == 0)
         {
            mant <<= 1;
            exp--;
         }
         mant &= 0x3FF;
         bits = sign | (exp << 23) | (mant << 13);
      }
   }
   else if (exp == 31)
      bits = sign | 0x7F800000u | (mant << 13);
   else
      bits = sign | ((exp + 127 - 15) << 23) | (mant << 13);
   float f;
   memcpy(&f, &bits, 4);
   return f;
}

inline uint8_t LinearToSrgb8(float v)
{
   v = std::clamp(v, 0.f, 1.f);
   const float s = v <= 0.0031308f ? v * 12.92f : 1.055f * powf(v, 1.f / 2.4f) - 0.055f;
   return (uint8_t)std::lround(s * 255.f);
}

bool WritePng(const std::wstring& path, uint32_t w, uint32_t h, const std::vector<uint8_t>& bgra)
{
   bool ok = false;
   std::thread worker([&]() {
      const HRESULT hrInit = CoInitializeEx(nullptr, COINIT_MULTITHREADED);
      {
         std::error_code ec;
         const fs::path parent = fs::path(path).parent_path();
         if (!parent.empty())
            fs::create_directories(parent, ec);
         const std::wstring tmp = path + L".tmp";
         IWICImagingFactory* factory = nullptr;
         IWICStream* stream = nullptr;
         IWICBitmapEncoder* encoder = nullptr;
         IWICBitmapFrameEncode* frame = nullptr;
         HRESULT hr = CoCreateInstance(CLSID_WICImagingFactory, nullptr, CLSCTX_INPROC_SERVER, IID_PPV_ARGS(&factory));
         if (SUCCEEDED(hr))
            hr = factory->CreateStream(&stream);
         if (SUCCEEDED(hr))
            hr = stream->InitializeFromFilename(tmp.c_str(), GENERIC_WRITE);
         if (SUCCEEDED(hr))
            hr = factory->CreateEncoder(GUID_ContainerFormatPng, nullptr, &encoder);
         if (SUCCEEDED(hr))
            hr = encoder->Initialize(stream, WICBitmapEncoderNoCache);
         if (SUCCEEDED(hr))
            hr = encoder->CreateNewFrame(&frame, nullptr);
         if (SUCCEEDED(hr))
            hr = frame->Initialize(nullptr);
         if (SUCCEEDED(hr))
            hr = frame->SetSize(w, h);
         WICPixelFormatGUID fmt = GUID_WICPixelFormat32bppBGRA;
         if (SUCCEEDED(hr))
            hr = frame->SetPixelFormat(&fmt);
         if (SUCCEEDED(hr) && fmt != GUID_WICPixelFormat32bppBGRA)
            hr = E_FAIL;
         if (SUCCEEDED(hr))
            hr = frame->WritePixels(h, w * 4, (UINT)bgra.size(), const_cast<BYTE*>(bgra.data()));
         if (SUCCEEDED(hr))
            hr = frame->Commit();
         if (SUCCEEDED(hr))
            hr = encoder->Commit();
         if (frame)
            frame->Release();
         if (encoder)
            encoder->Release();
         if (stream)
            stream->Release();
         if (factory)
            factory->Release();
         if (SUCCEEDED(hr))
            ok = MoveFileExW(tmp.c_str(), path.c_str(), MOVEFILE_REPLACE_EXISTING) != FALSE;
         else
         {
            Log("PNG encoding failed: hr=0x%08lX", (unsigned long)hr);
            DeleteFileW(tmp.c_str());
         }
      }
      if (SUCCEEDED(hrInit))
         CoUninitialize();
   });
   worker.join();
   return ok;
}

bool EncodeAndSave(std::vector<uint8_t>& bgra, UINT w, UINT h, const Config& cfg);

// Converts one pixel to BGRA8 (sRGB encoded)
inline void StorePixel(uint8_t* dst, float r, float g, float b, bool linear, const Config& cfg)
{
   if (linear || cfg.srgbMode == 1)
   {
      dst[0] = LinearToSrgb8(b); dst[1] = LinearToSrgb8(g); dst[2] = LinearToSrgb8(r);
   }
   else
   {
      dst[0] = (uint8_t)std::lround(std::clamp(b, 0.f, 1.f) * 255.f);
      dst[1] = (uint8_t)std::lround(std::clamp(g, 0.f, 1.f) * 255.f);
      dst[2] = (uint8_t)std::lround(std::clamp(r, 0.f, 1.f) * 255.f);
   }
   dst[3] = 255;
}

// OpenGL readback. Must run on the thread that has the application GL context current (OpenComposite submits
// frames from the VPX render thread). GL textures are stored bottom-up, so the image is flipped.
typedef void (APIENTRY* PFN_glGetTextureSubImage)(GLuint texture, GLint level, GLint xoffset, GLint yoffset, GLint zoffset, GLsizei width, GLsizei height,
   GLsizei depth, GLenum format, GLenum type, GLsizei bufSize, void* pixels);

bool ReadPixelsGL(Swapchain* sc, uint32_t imageIndex, uint32_t arrayIndex, XrRect2Di rect, const Config& cfg, std::vector<uint8_t>& bgra, UINT& w, UINT& h, bool& retry)
{
   retry = false;
   if (wglGetCurrentContext() == nullptr)
   {
      retry = true;
      return false;
   }
   const uint32_t texW = sc->info.width, texH = sc->info.height, layers = std::max(1u, sc->info.arraySize);
   rect.offset.x = std::clamp(rect.offset.x, 0, (int32_t)texW - 1);
   rect.offset.y = std::clamp(rect.offset.y, 0, (int32_t)texH - 1);
   rect.extent.width = std::clamp(rect.extent.width, 1, (int32_t)texW - rect.offset.x);
   rect.extent.height = std::clamp(rect.extent.height, 1, (int32_t)texH - rect.offset.y);
   w = (UINT)rect.extent.width;
   h = (UINT)rect.extent.height;
   const bool isFloat = sc->info.format == GL_RGBA16F;
   const bool supported = isFloat || sc->info.format == GL_SRGB8_ALPHA8 || sc->info.format == GL_RGBA8 || sc->info.format == GL_RGB10_A2;
   if (!supported)
   {
      Log("Capture: unsupported GL format 0x%04X", (unsigned)sc->info.format);
      return false;
   }
   const size_t bpp = isFloat ? 16 : 4;
   const uint32_t layer = std::min(arrayIndex, layers - 1);

   // GL 4.5: read only the needed layer and rectangle (much faster, matters for video)
   static PFN_glGetTextureSubImage pGetTextureSubImage = reinterpret_cast<PFN_glGetTextureSubImage>(wglGetProcAddress("glGetTextureSubImage"));
   std::vector<uint8_t> raw;
   size_t rowStride, layerOffset;
   int32_t baseX, baseY;
   while (glGetError() != GL_NO_ERROR) { }
   GLint prevPack = 4;
   glGetIntegerv(GL_PACK_ALIGNMENT, &prevPack);
   glPixelStorei(GL_PACK_ALIGNMENT, 4);
   bool done = false;
   if (pGetTextureSubImage)
   {
      raw.resize((size_t)w * h * bpp);
      pGetTextureSubImage(sc->glImages[imageIndex], 0, rect.offset.x, rect.offset.y, sc->glTarget == GL_TEXTURE_2D ? 0 : (GLint)layer, (GLsizei)w, (GLsizei)h, 1, GL_RGBA,
         isFloat ? GL_FLOAT : GL_UNSIGNED_BYTE, (GLsizei)raw.size(), raw.data());
      if (glGetError() == GL_NO_ERROR)
      {
         done = true;
         rowStride = (size_t)w * bpp;
         layerOffset = 0;
         baseX = 0;
         baseY = 0;
      }
      else
      {
         static bool logged = false;
         if (!logged)
            Log("Capture: glGetTextureSubImage failed, using glGetTexImage");
         logged = true;
      }
   }
   if (!done)
   {
      raw.assign((size_t)texW * texH * layers * bpp, 0);
      GLint prevBinding = 0;
      glGetIntegerv(sc->glTarget == GL_TEXTURE_2D ? GL_TEXTURE_BINDING_2D : GL_TEXTURE_BINDING_2D_ARRAY, &prevBinding);
      glBindTexture(sc->glTarget, sc->glImages[imageIndex]);
      glGetTexImage(sc->glTarget, 0, GL_RGBA, isFloat ? GL_FLOAT : GL_UNSIGNED_BYTE, raw.data());
      glBindTexture(sc->glTarget, (GLuint)prevBinding);
      rowStride = (size_t)texW * bpp;
      layerOffset = (size_t)layer * texW * texH * bpp;
      baseX = rect.offset.x;
      baseY = rect.offset.y;
   }
   glPixelStorei(GL_PACK_ALIGNMENT, prevPack);
   const GLenum err = glGetError();
   if (err != GL_NO_ERROR)
   {
      Log("Capture: GL readback failed (0x%04X)", err);
      return false;
   }
   bgra.resize((size_t)w * h * 4);
   for (UINT y = 0; y < h; y++)
   {
      // GL row 0 is the bottom row; imageRect is expressed in the same (bottom-left origin) convention
      const size_t srcRow = (size_t)baseY + (h - 1 - y);
      const uint8_t* row = raw.data() + layerOffset + srcRow * rowStride;
      uint8_t* dst = bgra.data() + (size_t)y * w * 4;
      if (!isFloat && cfg.srgbMode == 0)
      {
         const uint8_t* px = row + (size_t)baseX * 4;
         for (UINT x = 0; x < w; x++, dst += 4, px += 4)
         {
            dst[0] = px[2]; dst[1] = px[1]; dst[2] = px[0]; dst[3] = 255;
         }
         continue;
      }
      for (UINT x = 0; x < w; x++, dst += 4)
      {
         const size_t sx = (size_t)baseX + x;
         if (isFloat)
         {
            const float* px = reinterpret_cast<const float*>(row) + sx * 4;
            StorePixel(dst, px[0], px[1], px[2], true, cfg);
         }
         else
         {
            const uint8_t* px = row + sx * 4;
            StorePixel(dst, px[0] / 255.f, px[1] / 255.f, px[2] / 255.f, false, cfg);
         }
      }
   }
   return true;
}

// Reads one view of a swapchain image into top-down BGRA (8 bit sRGB)
bool GrabFrame(Session* s, Swapchain* sc, uint32_t imageIndex, uint32_t arrayIndex, XrRect2Di rect, const Config& cfg, std::vector<uint8_t>& bgra, UINT& w, UINT& h, bool& retry)
{
   retry = false;
   if (imageIndex >= sc->Count())
      return false;
   if (sc->gl)
      return ReadPixelsGL(sc, imageIndex, arrayIndex, rect, cfg, bgra, w, h, retry);

   const D3D11_TEXTURE2D_DESC& d = sc->desc;
   rect.offset.x = std::clamp(rect.offset.x, 0, (int32_t)d.Width - 1);
   rect.offset.y = std::clamp(rect.offset.y, 0, (int32_t)d.Height - 1);
   rect.extent.width = std::clamp(rect.extent.width, 1, (int32_t)d.Width - rect.offset.x);
   rect.extent.height = std::clamp(rect.extent.height, 1, (int32_t)d.Height - rect.offset.y);
   w = (UINT)rect.extent.width;
   h = (UINT)rect.extent.height;

   // Staging texture is kept for the next frame (video records many frames of the same size)
   if (s->staging)
   {
      D3D11_TEXTURE2D_DESC cur {};
      s->staging->GetDesc(&cur);
      if (cur.Width != w || cur.Height != h || cur.Format != d.Format)
      {
         s->staging->Release();
         s->staging = nullptr;
      }
   }
   HRESULT hr = S_OK;
   if (s->staging == nullptr)
   {
      D3D11_TEXTURE2D_DESC sd {};
      sd.Width = w;
      sd.Height = h;
      sd.MipLevels = 1;
      sd.ArraySize = 1;
      sd.Format = d.Format;
      sd.SampleDesc.Count = 1;
      sd.Usage = D3D11_USAGE_STAGING;
      sd.CPUAccessFlags = D3D11_CPU_ACCESS_READ;
      hr = s->device->CreateTexture2D(&sd, nullptr, &s->staging);
      if (FAILED(hr))
      {
         Log("Capture: failed to create staging texture (hr=0x%08lX)", (unsigned long)hr);
         s->staging = nullptr;
         return false;
      }
   }
   ID3D11Texture2D* staging = s->staging;
   ID3D11Texture2D* src = sc->images[imageIndex];
   ID3D11Texture2D* resolved = nullptr;
   UINT srcSub = D3D11CalcSubresource(0, arrayIndex, d.MipLevels);
   if (d.SampleDesc.Count > 1)
   {
      D3D11_TEXTURE2D_DESC rd = d;
      rd.ArraySize = 1;
      rd.MipLevels = 1;
      rd.SampleDesc.Count = 1;
      rd.SampleDesc.Quality = 0;
      rd.BindFlags = 0;
      rd.MiscFlags = 0;
      if (SUCCEEDED(s->device->CreateTexture2D(&rd, nullptr, &resolved)))
      {
         s->context->ResolveSubresource(resolved, 0, src, srcSub, (DXGI_FORMAT)sc->info.format);
         src = resolved;
         srcSub = 0;
      }
   }
   D3D11_BOX box { (UINT)rect.offset.x, (UINT)rect.offset.y, 0, (UINT)rect.offset.x + w, (UINT)rect.offset.y + h, 1 };
   s->context->CopySubresourceRegion(staging, 0, 0, 0, 0, src, srcSub, &box);
   D3D11_MAPPED_SUBRESOURCE m {};
   hr = s->context->Map(staging, 0, D3D11_MAP_READ, 0, &m);
   if (resolved)
      resolved->Release();
   if (FAILED(hr))
   {
      Log("Capture: failed to map staging texture (hr=0x%08lX)", (unsigned long)hr);
      return false;
   }

   bgra.resize((size_t)w * h * 4);
   const DXGI_FORMAT fmt = (DXGI_FORMAT)sc->info.format;
   bool supported = true;
   for (UINT y = 0; y < h && supported; y++)
   {
      const uint8_t* row = static_cast<const uint8_t*>(m.pData) + (size_t)y * m.RowPitch;
      uint8_t* dst = bgra.data() + (size_t)y * w * 4;
      if (cfg.srgbMode == 0 && (fmt == DXGI_FORMAT_R8G8B8A8_UNORM || fmt == DXGI_FORMAT_R8G8B8A8_UNORM_SRGB))
      {
         for (UINT x = 0; x < w; x++, dst += 4)
         {
            dst[0] = row[x * 4 + 2]; dst[1] = row[x * 4 + 1]; dst[2] = row[x * 4 + 0]; dst[3] = 255;
         }
         continue;
      }
      if (cfg.srgbMode == 0 && (fmt == DXGI_FORMAT_B8G8R8A8_UNORM || fmt == DXGI_FORMAT_B8G8R8A8_UNORM_SRGB))
      {
         for (UINT x = 0; x < w; x++, dst += 4)
         {
            dst[0] = row[x * 4 + 0]; dst[1] = row[x * 4 + 1]; dst[2] = row[x * 4 + 2]; dst[3] = 255;
         }
         continue;
      }
      for (UINT x = 0; x < w; x++, dst += 4)
      {
         float r, g, b;
         bool linear;
         switch (fmt)
         {
         case DXGI_FORMAT_R8G8B8A8_UNORM:
         case DXGI_FORMAT_R8G8B8A8_UNORM_SRGB:
            r = row[x * 4 + 0] / 255.f; g = row[x * 4 + 1] / 255.f; b = row[x * 4 + 2] / 255.f;
            linear = false;
            break;
         case DXGI_FORMAT_B8G8R8A8_UNORM:
         case DXGI_FORMAT_B8G8R8A8_UNORM_SRGB:
            b = row[x * 4 + 0] / 255.f; g = row[x * 4 + 1] / 255.f; r = row[x * 4 + 2] / 255.f;
            linear = false;
            break;
         case DXGI_FORMAT_R16G16B16A16_FLOAT:
         {
            const uint16_t* px = reinterpret_cast<const uint16_t*>(row) + x * 4;
            r = HalfToFloat(px[0]); g = HalfToFloat(px[1]); b = HalfToFloat(px[2]);
            linear = true;
            break;
         }
         default: supported = false; r = g = b = 0.f; linear = false; break;
         }
         if (!supported)
            break;
         StorePixel(dst, r, g, b, linear, cfg);
      }
   }
   s->context->Unmap(staging, 0);
   if (!supported)
   {
      Log("Capture: unsupported swapchain format %d", (int)fmt);
      return false;
   }
   return true;
}

bool CaptureImage(Session* s, Swapchain* sc, uint32_t imageIndex, uint32_t arrayIndex, XrRect2Di rect, const Config& cfg, bool& retry)
{
   std::vector<uint8_t> bgra;
   UINT w = 0, h = 0;
   if (!GrabFrame(s, sc, imageIndex, arrayIndex, rect, cfg, bgra, w, h, retry))
      return false;
   return EncodeAndSave(bgra, w, h, cfg);
}

// Supersampling downscale + PNG
bool EncodeAndSave(std::vector<uint8_t>& bgra, UINT w, UINT h, const Config& cfg)
{
   // Downscale (box filter in linear light) when the app rendered at a multiple of the target size
   UINT outW = w, outH = h;
   const UINT ss = (UINT)cfg.supersample;
   if (ss > 1 && w >= ss && h >= ss)
   {
      float lut[256];
      for (int i = 0; i < 256; i++)
      {
         const float v = i / 255.f;
         lut[i] = v <= 0.04045f ? v / 12.92f : powf((v + 0.055f) / 1.055f, 2.4f);
      }
      outW = w / ss;
      outH = h / ss;
      std::vector<uint8_t> small((size_t)outW * outH * 4);
      const float inv = 1.f / (float)(ss * ss);
      for (UINT y = 0; y < outH; y++)
         for (UINT x = 0; x < outW; x++)
         {
            float acc[3] = { 0.f, 0.f, 0.f };
            for (UINT sy = 0; sy < ss; sy++)
            {
               const uint8_t* src = bgra.data() + (((size_t)(y * ss + sy) * w) + (size_t)x * ss) * 4;
               for (UINT sx = 0; sx < ss; sx++, src += 4)
               {
                  acc[0] += lut[src[0]];
                  acc[1] += lut[src[1]];
                  acc[2] += lut[src[2]];
               }
            }
            uint8_t* dst = small.data() + ((size_t)y * outW + x) * 4;
            dst[0] = LinearToSrgb8(acc[0] * inv);
            dst[1] = LinearToSrgb8(acc[1] * inv);
            dst[2] = LinearToSrgb8(acc[2] * inv);
            dst[3] = 255;
         }
      bgra.swap(small);
   }
   const bool ok = WritePng(cfg.output, outW, outH, bgra);
   Log(ok ? "Capture saved: %s (%ux%u, rendered %ux%u)" : "Capture FAILED: %s (%ux%u, rendered %ux%u)", Narrow(cfg.output).c_str(), outW, outH, w, h);
   return ok;
}


// =============================================================================================
// Video encoder (Media Foundation, H.264 in MP4). Runs in its own thread so recording is not slowed down
// by encoding; frames are queued in memory. Constant frame rate: each output frame n (time n/fps) takes the
// newest recorded frame whose time is <= n/fps (frames are repeated or dropped when needed).
// =============================================================================================

// Media Foundation is loaded at run time, so pictures still work on Windows editions without it (N editions)
struct MfApi
{
   HRESULT(WINAPI* Startup)(ULONG, DWORD) = nullptr;
   HRESULT(WINAPI* Shutdown)() = nullptr;
   HRESULT(WINAPI* CreateAttributes)(IMFAttributes**, UINT32) = nullptr;
   HRESULT(WINAPI* CreateMediaType)(IMFMediaType**) = nullptr;
   HRESULT(WINAPI* CreateMemoryBuffer)(DWORD, IMFMediaBuffer**) = nullptr;
   HRESULT(WINAPI* CreateSample)(IMFSample**) = nullptr;
   HRESULT(WINAPI* CreateSinkWriterFromURL)(LPCWSTR, IMFByteStream*, IMFAttributes*, IMFSinkWriter**) = nullptr;

   bool Load()
   {
      HMODULE plat = LoadLibraryW(L"mfplat.dll");
      HMODULE rw = LoadLibraryW(L"mfreadwrite.dll");
      if (!plat || !rw)
         return false;
      Startup = reinterpret_cast<decltype(Startup)>(GetProcAddress(plat, "MFStartup"));
      Shutdown = reinterpret_cast<decltype(Shutdown)>(GetProcAddress(plat, "MFShutdown"));
      CreateAttributes = reinterpret_cast<decltype(CreateAttributes)>(GetProcAddress(plat, "MFCreateAttributes"));
      CreateMediaType = reinterpret_cast<decltype(CreateMediaType)>(GetProcAddress(plat, "MFCreateMediaType"));
      CreateMemoryBuffer = reinterpret_cast<decltype(CreateMemoryBuffer)>(GetProcAddress(plat, "MFCreateMemoryBuffer"));
      CreateSample = reinterpret_cast<decltype(CreateSample)>(GetProcAddress(plat, "MFCreateSample"));
      CreateSinkWriterFromURL = reinterpret_cast<decltype(CreateSinkWriterFromURL)>(GetProcAddress(rw, "MFCreateSinkWriterFromURL"));
      return Startup && Shutdown && CreateAttributes && CreateMediaType && CreateMemoryBuffer && CreateSample && CreateSinkWriterFromURL;
   }
};
MfApi g_mf;

inline void SetSize(IMFAttributes* a, REFGUID key, UINT32 hi, UINT32 lo) { a->SetUINT64(key, ((UINT64)hi << 32) | lo); }

class VideoEncoder
{
public:
   bool Start(const std::wstring& path, UINT w, UINT h, float fps, float seconds, float mbps, bool hardware)
   {
      m_hardware = hardware;
      m_path = path;
      m_theora = _wcsicmp(std::filesystem::path(path).extension().c_str(), L".ogv") == 0;
      m_w = w;
      m_h = h;
      m_fps = std::max(1, (int)std::lround(fps));
      m_total = std::max(1, (int)std::lround(seconds * m_fps));
      m_bitrate = (UINT32)(mbps * 1000000.f);
      m_thread = std::thread([this] { Run(); });
      std::unique_lock<std::mutex> lock(m_mutex);
      m_cv.wait(lock, [this] { return m_initDone; });
      return m_initOk;
   }

   void Push(std::vector<uint8_t>&& bgra, double time)
   {
      std::lock_guard<std::mutex> lock(m_mutex);
      m_queue.push_back({ std::move(bgra), time });
      m_cv.notify_all();
   }

   // Waits until everything is encoded and the file is closed
   bool Finish()
   {
      {
         std::lock_guard<std::mutex> lock(m_mutex);
         m_finish = true;
         m_cv.notify_all();
      }
      if (m_thread.joinable())
         m_thread.join();
      return m_ok;
   }

   int Total() const { return m_total; }

private:
   struct Item
   {
      std::vector<uint8_t> bgra;
      double time;
   };

   HRESULT CreateWriter(bool hardware)
   {
      IMFAttributes* attr = nullptr;
      HRESULT hr = g_mf.CreateAttributes(&attr, 3);
      if (SUCCEEDED(hr))
      {
         attr->SetUINT32(MF_READWRITE_ENABLE_HARDWARE_TRANSFORMS, hardware ? TRUE : FALSE);
         attr->SetUINT32(MF_SINK_WRITER_DISABLE_THROTTLING, TRUE);
         attr->SetGUID(MF_TRANSCODE_CONTAINERTYPE, MFTranscodeContainerType_MPEG4);
         hr = g_mf.CreateSinkWriterFromURL(m_path.c_str(), nullptr, attr, &m_writer);
         attr->Release();
      }
      IMFMediaType* outType = nullptr;
      if (SUCCEEDED(hr))
         hr = g_mf.CreateMediaType(&outType);
      if (SUCCEEDED(hr))
      {
         outType->SetGUID(MF_MT_MAJOR_TYPE, MFMediaType_Video);
         outType->SetGUID(MF_MT_SUBTYPE, MFVideoFormat_H264);
         outType->SetUINT32(MF_MT_AVG_BITRATE, m_bitrate);
         outType->SetUINT32(MF_MT_INTERLACE_MODE, MFVideoInterlace_Progressive);
         outType->SetUINT32(MF_MT_MPEG2_PROFILE, eAVEncH264VProfile_High);
         SetSize(outType, MF_MT_FRAME_SIZE, m_w, m_h);
         SetSize(outType, MF_MT_FRAME_RATE, (UINT32)m_fps, 1);
         SetSize(outType, MF_MT_PIXEL_ASPECT_RATIO, 1, 1);
         hr = m_writer->AddStream(outType, &m_stream);
      }
      IMFMediaType* inType = nullptr;
      if (SUCCEEDED(hr))
         hr = g_mf.CreateMediaType(&inType);
      if (SUCCEEDED(hr))
      {
         inType->SetGUID(MF_MT_MAJOR_TYPE, MFMediaType_Video);
         inType->SetGUID(MF_MT_SUBTYPE, MFVideoFormat_RGB32);
         inType->SetUINT32(MF_MT_INTERLACE_MODE, MFVideoInterlace_Progressive);
         inType->SetUINT32(MF_MT_DEFAULT_STRIDE, m_w * 4); // positive stride: top-down rows
         SetSize(inType, MF_MT_FRAME_SIZE, m_w, m_h);
         SetSize(inType, MF_MT_FRAME_RATE, (UINT32)m_fps, 1);
         SetSize(inType, MF_MT_PIXEL_ASPECT_RATIO, 1, 1);
         hr = m_writer->SetInputMediaType(m_stream, inType, nullptr);
      }
      if (SUCCEEDED(hr))
         hr = m_writer->BeginWriting();
      if (outType)
         outType->Release();
      if (inType)
         inType->Release();
      if (FAILED(hr) && m_writer)
      {
         m_writer->Release();
         m_writer = nullptr;
         DeleteFileW(m_path.c_str());
      }
      return hr;
   }

   bool WriteFrame(const std::vector<uint8_t>& bgra, int n)
   {
      const DWORD size = m_w * m_h * 4;
      IMFMediaBuffer* buf = nullptr;
      IMFSample* sample = nullptr;
      HRESULT hr = g_mf.CreateMemoryBuffer(size, &buf);
      BYTE* data = nullptr;
      if (SUCCEEDED(hr))
         hr = buf->Lock(&data, nullptr, nullptr);
      if (SUCCEEDED(hr))
      {
         memcpy(data, bgra.data(), std::min<size_t>(size, bgra.size()));
         buf->Unlock();
         buf->SetCurrentLength(size);
         hr = g_mf.CreateSample(&sample);
      }
      if (SUCCEEDED(hr))
      {
         sample->AddBuffer(buf);
         sample->SetSampleTime((LONGLONG)n * 10000000LL / m_fps);
         sample->SetSampleDuration(10000000LL / m_fps);
         hr = m_writer->WriteSample(m_stream, sample);
      }
      if (sample)
         sample->Release();
      if (buf)
         buf->Release();
      if (FAILED(hr))
         Log("Video: WriteSample failed (hr=0x%08lX)", (unsigned long)hr);
      return SUCCEEDED(hr);
   }

   // Ogg Theora (.ogv) for players that only support Theora (e.g. Godot)
   void RunTheora()
   {
      FILE* f = _wfopen(m_path.c_str(), L"wb");
      TheoraWriter tw;
      const bool opened = f != nullptr && tw.Open(f, m_w, m_h, m_fps, 48, (long)m_bitrate, 2);   // speed level 2: ~as good as 0, faster; 3 loses ~6 dB
      {
         std::lock_guard<std::mutex> lock(m_mutex);
         m_initOk = opened;
         m_initDone = true;
         m_cv.notify_all();
      }
      if (!opened)
      {
         Log("Video: could not create %s", Narrow(m_path).c_str());
         if (f)
            fclose(f);
         m_ok = false;
         return;
      }
      Log("Video: recording %s (Ogg Theora, %ux%u, %d fps, %d frames)", Narrow(m_path).c_str(), m_w, m_h, m_fps, m_total);
      int next = 0;
      bool ok = true;
      std::vector<uint8_t> last;
      for (;;)
      {
         Item item;
         {
            std::unique_lock<std::mutex> lock(m_mutex);
            m_cv.wait(lock, [this] { return !m_queue.empty() || m_finish; });
            if (m_queue.empty())
               break;
            item = std::move(m_queue.front());
            m_queue.pop_front();
         }
         while (next < m_total && (double)next / m_fps <= item.time + 0.5 / m_fps)
         {
            ok = tw.WriteFrame(item.bgra.data(), next == m_total - 1) && ok;
            next++;
         }
         last = std::move(item.bgra);
      }
      while (next < m_total && !last.empty())
      {
         ok = tw.WriteFrame(last.data(), next == m_total - 1) && ok;
         next++;
      }
      tw.Close();
      ok = fclose(f) == 0 && ok;
      m_ok = ok && next > 0;
      Log(m_ok ? "Video saved: %s (%d frames)" : "Video FAILED: %s (%d frames)", Narrow(m_path).c_str(), next);
   }

   void Run()
   {
      if (m_theora)
      {
         RunTheora();
         return;
      }
      const HRESULT hrCo = CoInitializeEx(nullptr, COINIT_MULTITHREADED);
      HRESULT hr = g_mf.Load() ? g_mf.Startup(MF_VERSION, MFSTARTUP_LITE) : HRESULT_FROM_WIN32(ERROR_MOD_NOT_FOUND);
      if (SUCCEEDED(hr))
      {
         hr = CreateWriter(m_hardware);
         if (FAILED(hr) && m_hardware)
         {
            Log("Video: hardware encoder not usable (hr=0x%08lX), using the software encoder", (unsigned long)hr);
            hr = CreateWriter(false);
         }
      }
      {
         std::lock_guard<std::mutex> lock(m_mutex);
         m_initOk = SUCCEEDED(hr);
         m_initDone = true;
         m_cv.notify_all();
      }
      if (FAILED(hr))
      {
         Log("Video: could not create %s (hr=0x%08lX)", Narrow(m_path).c_str(), (unsigned long)hr);
         m_ok = false;
         g_mf.Shutdown();
         if (SUCCEEDED(hrCo))
            CoUninitialize();
         return;
      }
      Log("Video: recording %s (%ux%u, %d fps, %d frames)", Narrow(m_path).c_str(), m_w, m_h, m_fps, m_total);
      int next = 0;
      bool ok = true;
      std::vector<uint8_t> last;
      for (;;)
      {
         Item item;
         {
            std::unique_lock<std::mutex> lock(m_mutex);
            m_cv.wait(lock, [this] { return !m_queue.empty() || m_finish; });
            if (m_queue.empty())
               break;
            item = std::move(m_queue.front());
            m_queue.pop_front();
         }
         // Emit all output frames whose time has been reached by this recorded frame
         while (next < m_total && (double)next / m_fps <= item.time + 0.5 / m_fps)
         {
            if (!WriteFrame(item.bgra, next) && next == 0 && m_hardware)
            {
               // Some hardware encoders accept the format but fail on the first frame: start over in software
               Log("Video: hardware encoder failed on the first frame, using the software encoder");
               m_writer->Release();
               m_writer = nullptr;
               DeleteFileW(m_path.c_str());
               m_hardware = false;
               if (FAILED(CreateWriter(false)) || !WriteFrame(item.bgra, next))
               {
                  ok = false;
                  break;
               }
            }
            next++;
         }
         if (m_writer == nullptr)
            break;
         last = std::move(item.bgra);
      }
      if (m_writer == nullptr)
      {
         Log("Video FAILED: %s", Narrow(m_path).c_str());
         m_ok = false;
         g_mf.Shutdown();
         if (SUCCEEDED(hrCo))
            CoUninitialize();
         return;
      }
      // Pad the end with the last frame
      while (next < m_total && !last.empty())
         ok = WriteFrame(last, next++) && ok;
      hr = m_writer->Finalize();
      if (FAILED(hr))
      {
         Log("Video: Finalize failed (hr=0x%08lX)", (unsigned long)hr);
         ok = false;
      }
      m_writer->Release();
      m_writer = nullptr;
      g_mf.Shutdown();
      if (SUCCEEDED(hrCo))
         CoUninitialize();
      m_ok = ok && next > 0;
      Log(m_ok ? "Video saved: %s (%d frames)" : "Video FAILED: %s (%d frames)", Narrow(m_path).c_str(), next);
   }

   std::wstring m_path;
   UINT m_w = 0, m_h = 0;
   int m_fps = 30, m_total = 150;
   UINT32 m_bitrate = 12000000;
   bool m_hardware = true;
   bool m_theora = false;
   IMFSinkWriter* m_writer = nullptr;
   DWORD m_stream = 0;
   std::thread m_thread;
   std::mutex m_mutex;
   std::condition_variable m_cv;
   std::deque<Item> m_queue;
   bool m_finish = false;
   bool m_initDone = false, m_initOk = false;
   bool m_ok = false;
};

// =============================================================================================
// OpenXR API implementation
// =============================================================================================

#define XRFN XRAPI_ATTR XrResult XRAPI_CALL

XRFN rt_xrGetInstanceProcAddr(XrInstance instance, const char* name, PFN_xrVoidFunction* function);

XRFN rt_xrEnumerateApiLayerProperties(uint32_t, uint32_t* countOutput, XrApiLayerProperties*)
{
   if (countOutput)
      *countOutput = 0;
   return XR_SUCCESS;
}

XRFN rt_xrEnumerateInstanceExtensionProperties(const char* layerName, uint32_t capacity, uint32_t* countOutput, XrExtensionProperties* props)
{
   if (layerName != nullptr && layerName[0] != 0)
      return XR_ERROR_API_LAYER_NOT_PRESENT;
   const uint32_t n = (uint32_t)std::size(kExtensions);
   if (countOutput == nullptr)
      return XR_ERROR_VALIDATION_FAILURE;
   *countOutput = n;
   if (capacity == 0)
      return XR_SUCCESS;
   if (capacity < n || props == nullptr)
      return XR_ERROR_SIZE_INSUFFICIENT;
   for (uint32_t i = 0; i < n; i++)
   {
      strncpy_s(props[i].extensionName, XR_MAX_EXTENSION_NAME_SIZE, kExtensions[i].name, _TRUNCATE);
      props[i].extensionVersion = kExtensions[i].version;
   }
   return XR_SUCCESS;
}

XRFN rt_xrCreateInstance(const XrInstanceCreateInfo* createInfo, XrInstance* instance)
{
   std::lock_guard<std::recursive_mutex> lock(g_mutex);
   if (createInfo == nullptr || instance == nullptr)
      return XR_ERROR_VALIDATION_FAILURE;
   if (XR_VERSION_MAJOR(createInfo->applicationInfo.apiVersion) != 1)
      return XR_ERROR_API_VERSION_UNSUPPORTED;
   for (uint32_t i = 0; i < createInfo->enabledExtensionCount; i++)
   {
      const char* ext = createInfo->enabledExtensionNames[i];
      // XR_EXT_debug_utils is implemented by the OpenXR loader (OpenComposite may request it)
      const bool known = strcmp(ext, "XR_EXT_debug_utils") == 0
         || std::any_of(std::begin(kExtensions), std::end(kExtensions), [&](const ExtensionDef& e) { return strcmp(e.name, ext) == 0; });
      if (!known)
      {
         Log("xrCreateInstance: unsupported extension requested: %s", ext);
         return XR_ERROR_EXTENSION_NOT_PRESENT;
      }
   }
   if (g_instance.exists)
      return XR_ERROR_LIMIT_REACHED;
   g_instance = Instance {};
   g_instance.exists = true;
   *instance = InstanceHandle();
   LoadConfig(true);
   Log("xrCreateInstance: app='%s' api=%u.%u", createInfo->applicationInfo.applicationName, XR_VERSION_MAJOR(createInfo->applicationInfo.apiVersion),
      XR_VERSION_MINOR(createInfo->applicationInfo.apiVersion));
   return XR_SUCCESS;
}

XRFN rt_xrDestroyInstance(XrInstance)
{
   std::lock_guard<std::recursive_mutex> lock(g_mutex);
   g_instance = Instance {};
   Log("xrDestroyInstance");
   return XR_SUCCESS;
}

XRFN rt_xrGetInstanceProperties(XrInstance, XrInstanceProperties* props)
{
   if (props == nullptr)
      return XR_ERROR_VALIDATION_FAILURE;
   props->runtimeVersion = XR_MAKE_VERSION(7, 0, 0);
   strncpy_s(props->runtimeName, XR_MAX_RUNTIME_NAME_SIZE, "VPX Capture Runtime (virtual headset)", _TRUNCATE);
   return XR_SUCCESS;
}

XRFN rt_xrPollEvent(XrInstance, XrEventDataBuffer* eventData)
{
   std::lock_guard<std::recursive_mutex> lock(g_mutex);
   if (eventData == nullptr)
      return XR_ERROR_VALIDATION_FAILURE;
   if (g_instance.events.empty())
      return XR_EVENT_UNAVAILABLE;
   *eventData = g_instance.events.front();
   g_instance.events.pop_front();
   return XR_SUCCESS;
}

XRFN rt_xrResultToString(XrInstance, XrResult value, char buffer[XR_MAX_RESULT_STRING_SIZE])
{
   const char* s = nullptr;
#define RT_RESULT_CASE(name, val) \
   case name: s = #name; break;
   switch (value)
   {
      XR_LIST_ENUM_XrResult(RT_RESULT_CASE) default: break;
   }
#undef RT_RESULT_CASE
   if (s)
      strncpy_s(buffer, XR_MAX_RESULT_STRING_SIZE, s, _TRUNCATE);
   else
      snprintf(buffer, XR_MAX_RESULT_STRING_SIZE, "%s_%d", value < 0 ? "XR_UNKNOWN_FAILURE" : "XR_UNKNOWN_SUCCESS", (int)value);
   return XR_SUCCESS;
}

XRFN rt_xrStructureTypeToString(XrInstance, XrStructureType value, char buffer[XR_MAX_STRUCTURE_NAME_SIZE])
{
   snprintf(buffer, XR_MAX_STRUCTURE_NAME_SIZE, "XR_STRUCTURE_TYPE_%d", (int)value);
   return XR_SUCCESS;
}

XRFN rt_xrGetSystem(XrInstance, const XrSystemGetInfo* getInfo, XrSystemId* systemId)
{
   if (getInfo == nullptr || systemId == nullptr)
      return XR_ERROR_VALIDATION_FAILURE;
   if (getInfo->formFactor != XR_FORM_FACTOR_HEAD_MOUNTED_DISPLAY)
      return XR_ERROR_FORM_FACTOR_UNSUPPORTED;
   *systemId = kSystemId;
   return XR_SUCCESS;
}

XRFN rt_xrGetSystemProperties(XrInstance, XrSystemId systemId, XrSystemProperties* props)
{
   if (systemId != kSystemId)
      return XR_ERROR_SYSTEM_INVALID;
   if (props == nullptr)
      return XR_ERROR_VALIDATION_FAILURE;
   props->systemId = kSystemId;
   props->vendorId = 0;
   strncpy_s(props->systemName, XR_MAX_SYSTEM_NAME_SIZE, "VPX Capture Virtual Headset", _TRUNCATE);
   props->graphicsProperties.maxSwapchainImageWidth = 8192;
   props->graphicsProperties.maxSwapchainImageHeight = 8192;
   props->graphicsProperties.maxLayerCount = XR_MIN_COMPOSITION_LAYERS_SUPPORTED;
   props->trackingProperties.orientationTracking = XR_TRUE;
   props->trackingProperties.positionTracking = XR_TRUE;
   return XR_SUCCESS;
}

XRFN rt_xrEnumerateEnvironmentBlendModes(XrInstance, XrSystemId, XrViewConfigurationType, uint32_t capacity, uint32_t* countOutput, XrEnvironmentBlendMode* modes)
{
   return TwoCall(capacity, countOutput, modes, std::vector<XrEnvironmentBlendMode> { XR_ENVIRONMENT_BLEND_MODE_OPAQUE });
}

XRFN rt_xrEnumerateViewConfigurations(XrInstance, XrSystemId, uint32_t capacity, uint32_t* countOutput, XrViewConfigurationType* types)
{
   return TwoCall(capacity, countOutput, types, std::vector<XrViewConfigurationType> { XR_VIEW_CONFIGURATION_TYPE_PRIMARY_STEREO });
}

XRFN rt_xrGetViewConfigurationProperties(XrInstance, XrSystemId, XrViewConfigurationType type, XrViewConfigurationProperties* props)
{
   if (type != XR_VIEW_CONFIGURATION_TYPE_PRIMARY_STEREO)
      return XR_ERROR_VIEW_CONFIGURATION_TYPE_UNSUPPORTED;
   props->viewConfigurationType = type;
   props->fovMutable = XR_FALSE;
   return XR_SUCCESS;
}

XRFN rt_xrEnumerateViewConfigurationViews(XrInstance, XrSystemId, XrViewConfigurationType type, uint32_t capacity, uint32_t* countOutput, XrViewConfigurationView* views)
{
   if (type != XR_VIEW_CONFIGURATION_TYPE_PRIMARY_STEREO)
      return XR_ERROR_VIEW_CONFIGURATION_TYPE_UNSUPPORTED;
   if (countOutput == nullptr)
      return XR_ERROR_VALIDATION_FAILURE;
   *countOutput = 2;
   if (capacity == 0)
      return XR_SUCCESS;
   if (capacity < 2 || views == nullptr)
      return XR_ERROR_SIZE_INSUFFICIENT;
   const Config c = GetConfig();
   for (int i = 0; i < 2; i++)
   {
      views[i].recommendedImageRectWidth = (uint32_t)(c.width * c.supersample);
      views[i].recommendedImageRectHeight = (uint32_t)(c.height * c.supersample);
      views[i].maxImageRectWidth = 8192;
      views[i].maxImageRectHeight = 8192;
      views[i].recommendedSwapchainSampleCount = 1;
      views[i].maxSwapchainSampleCount = 1;
   }
   return XR_SUCCESS;
}

XRFN rt_xrGetD3D11GraphicsRequirementsKHR(XrInstance, XrSystemId systemId, XrGraphicsRequirementsD3D11KHR* req)
{
   if (systemId != kSystemId)
      return XR_ERROR_SYSTEM_INVALID;
   if (req == nullptr)
      return XR_ERROR_VALIDATION_FAILURE;
   IDXGIFactory1* factory = nullptr;
   if (FAILED(CreateDXGIFactory1(IID_PPV_ARGS(&factory))))
      return XR_ERROR_RUNTIME_FAILURE;
   IDXGIAdapter1* adapter = nullptr;
   XrResult result = XR_ERROR_RUNTIME_FAILURE;
   if (SUCCEEDED(factory->EnumAdapters1(0, &adapter)))
   {
      DXGI_ADAPTER_DESC1 desc {};
      adapter->GetDesc1(&desc);
      req->adapterLuid = desc.AdapterLuid;
      req->minFeatureLevel = D3D_FEATURE_LEVEL_11_0;
      Log("Graphics adapter: %s", Narrow(desc.Description).c_str());
      adapter->Release();
      result = XR_SUCCESS;
   }
   factory->Release();
   return result;
}

// Releases the images of a swapchain. OpenGL textures can only be deleted while a GL context is current
// on the calling thread (OpenComposite calls from the VPX render thread); otherwise they are left to the
// driver, which frees them with the context.
void ReleaseSwapchainImages(Swapchain* sc)
{
   for (ID3D11Texture2D* t : sc->images)
      t->Release();
   sc->images.clear();
   if (!sc->glImages.empty() && wglGetCurrentContext() != nullptr)
      glDeleteTextures((GLsizei)sc->glImages.size(), sc->glImages.data());
   sc->glImages.clear();
}

XRFN rt_xrGetOpenGLGraphicsRequirementsKHR(XrInstance, XrSystemId systemId, XrGraphicsRequirementsOpenGLKHR* req)
{
   if (systemId != kSystemId)
      return XR_ERROR_SYSTEM_INVALID;
   if (req == nullptr)
      return XR_ERROR_VALIDATION_FAILURE;
   req->minApiVersionSupported = XR_MAKE_VERSION(3, 0, 0);
   req->maxApiVersionSupported = XR_MAKE_VERSION(4, 6, 0);
   return XR_SUCCESS;
}

XRFN rt_xrCreateSession(XrInstance, const XrSessionCreateInfo* createInfo, XrSession* session)
{
   std::lock_guard<std::recursive_mutex> lock(g_mutex);
   if (createInfo == nullptr || session == nullptr)
      return XR_ERROR_VALIDATION_FAILURE;
   if (g_session != nullptr)
      return XR_ERROR_LIMIT_REACHED;
   if (auto* glb = reinterpret_cast<const XrGraphicsBindingOpenGLWin32KHR*>(FindInChain(createInfo->next, XR_TYPE_GRAPHICS_BINDING_OPENGL_WIN32_KHR)))
   {
      auto* s = new Session();
      s->gl = true;
      s->hdc = glb->hDC;
      s->hglrc = glb->hGLRC;
      g_session = s;
      *session = reinterpret_cast<XrSession>(s);
      PushSessionState(s, XR_SESSION_STATE_IDLE);
      PushSessionState(s, XR_SESSION_STATE_READY);
      Log("xrCreateSession: OK (OpenGL, GL %s)", reinterpret_cast<const char*>(glGetString(GL_VERSION) ? glGetString(GL_VERSION) : (const GLubyte*)"?"));
      return XR_SUCCESS;
   }
   auto* binding = reinterpret_cast<const XrGraphicsBindingD3D11KHR*>(FindInChain(createInfo->next, XR_TYPE_GRAPHICS_BINDING_D3D11_KHR));
   if (binding == nullptr || binding->device == nullptr)
   {
      Log("xrCreateSession: no D3D11/OpenGL graphics binding. VPX 10.8.1: set the graphics backend to Direct3D11.");
      return XR_ERROR_GRAPHICS_DEVICE_INVALID;
   }
   auto* s = new Session();
   s->device = binding->device;
   s->device->AddRef();
   s->device->GetImmediateContext(&s->context);
   // The application renders from its own threads while we read back in xrEndFrame: serialize context access.
   ID3D11Multithread* mt = nullptr;
   if (SUCCEEDED(s->context->QueryInterface(__uuidof(ID3D11Multithread), reinterpret_cast<void**>(&mt))))
   {
      mt->SetMultithreadProtected(TRUE);
      mt->Release();
   }
   g_session = s;
   *session = reinterpret_cast<XrSession>(s);
   PushSessionState(s, XR_SESSION_STATE_IDLE);
   PushSessionState(s, XR_SESSION_STATE_READY);
   Log("xrCreateSession: OK (Direct3D11)");
   return XR_SUCCESS;
}

Session* GetSession(XrSession h)
{
   auto* s = reinterpret_cast<Session*>(h);
   return (s != nullptr && s == g_session) ? s : nullptr;
}

XRFN rt_xrDestroySession(XrSession session)
{
   std::lock_guard<std::recursive_mutex> lock(g_mutex);
   Session* s = GetSession(session);
   if (s == nullptr)
      return XR_ERROR_HANDLE_INVALID;
   for (Swapchain* sc : s->swapchains)
   {
      ReleaseSwapchainImages(sc);
      delete sc;
   }
   for (Space* sp : s->spaces)
      delete sp;
   // Events of a destroyed session must not reach the application (OpenComposite checks the handle)
   auto& ev = g_instance.events;
   ev.erase(std::remove_if(ev.begin(), ev.end(),
               [s](const XrEventDataBuffer& b) {
                  return b.type == XR_TYPE_EVENT_DATA_SESSION_STATE_CHANGED
                     && reinterpret_cast<const XrEventDataSessionStateChanged*>(&b)->session == reinterpret_cast<XrSession>(s);
               }),
      ev.end());
   if (s->staging)
      s->staging->Release();
   if (s->context)
      s->context->Release();
   if (s->device)
      s->device->Release();
   delete s;
   g_session = nullptr;
   Log("xrDestroySession");
   return XR_SUCCESS;
}

XRFN rt_xrBeginSession(XrSession session, const XrSessionBeginInfo*)
{
   std::lock_guard<std::recursive_mutex> lock(g_mutex);
   Session* s = GetSession(session);
   if (s == nullptr)
      return XR_ERROR_HANDLE_INVALID;
   if (s->running)
      return XR_ERROR_SESSION_RUNNING;
   s->running = true;
   s->beginTime = NowXrTime();
   s->nextFrameTime = s->beginTime;
   PushSessionState(s, XR_SESSION_STATE_SYNCHRONIZED);
   PushSessionState(s, XR_SESSION_STATE_VISIBLE);
   PushSessionState(s, XR_SESSION_STATE_FOCUSED);
   Log("xrBeginSession");
   return XR_SUCCESS;
}

XRFN rt_xrEndSession(XrSession session)
{
   std::lock_guard<std::recursive_mutex> lock(g_mutex);
   Session* s = GetSession(session);
   if (s == nullptr)
      return XR_ERROR_HANDLE_INVALID;
   s->running = false;
   PushSessionState(s, XR_SESSION_STATE_IDLE);
   PushSessionState(s, XR_SESSION_STATE_EXITING);
   return XR_SUCCESS;
}

XRFN rt_xrRequestExitSession(XrSession session)
{
   std::lock_guard<std::recursive_mutex> lock(g_mutex);
   Session* s = GetSession(session);
   if (s == nullptr)
      return XR_ERROR_HANDLE_INVALID;
   PushSessionState(s, XR_SESSION_STATE_STOPPING);
   return XR_SUCCESS;
}

// ---- Spaces ----------------------------------------------------------------------------------

XRFN rt_xrEnumerateReferenceSpaces(XrSession, uint32_t capacity, uint32_t* countOutput, XrReferenceSpaceType* spaces)
{
   return TwoCall(capacity, countOutput, spaces,
      std::vector<XrReferenceSpaceType> { XR_REFERENCE_SPACE_TYPE_VIEW, XR_REFERENCE_SPACE_TYPE_LOCAL, XR_REFERENCE_SPACE_TYPE_STAGE });
}

XRFN rt_xrCreateReferenceSpace(XrSession session, const XrReferenceSpaceCreateInfo* createInfo, XrSpace* space)
{
   std::lock_guard<std::recursive_mutex> lock(g_mutex);
   Session* s = GetSession(session);
   if (s == nullptr)
      return XR_ERROR_HANDLE_INVALID;
   if (createInfo == nullptr || space == nullptr)
      return XR_ERROR_VALIDATION_FAILURE;
   SpaceKind kind;
   switch (createInfo->referenceSpaceType)
   {
   case XR_REFERENCE_SPACE_TYPE_VIEW: kind = SpaceKind::View; break;
   case XR_REFERENCE_SPACE_TYPE_LOCAL: kind = SpaceKind::Local; break;
   case XR_REFERENCE_SPACE_TYPE_STAGE: kind = SpaceKind::Stage; break;
   default: return XR_ERROR_REFERENCE_SPACE_UNSUPPORTED;
   }
   auto* sp = new Space { kind, createInfo->poseInReferenceSpace };
   s->spaces.push_back(sp);
   *space = reinterpret_cast<XrSpace>(sp);
   return XR_SUCCESS;
}

XRFN rt_xrCreateActionSpace(XrSession session, const XrActionSpaceCreateInfo* createInfo, XrSpace* space)
{
   std::lock_guard<std::recursive_mutex> lock(g_mutex);
   Session* s = GetSession(session);
   if (s == nullptr)
      return XR_ERROR_HANDLE_INVALID;
   if (createInfo == nullptr || space == nullptr)
      return XR_ERROR_VALIDATION_FAILURE;
   auto* sp = new Space { SpaceKind::Action, createInfo->poseInActionSpace };
   s->spaces.push_back(sp);
   *space = reinterpret_cast<XrSpace>(sp);
   return XR_SUCCESS;
}

XRFN rt_xrDestroySpace(XrSpace space)
{
   std::lock_guard<std::recursive_mutex> lock(g_mutex);
   auto* sp = reinterpret_cast<Space*>(space);
   if (g_session)
   {
      auto& v = g_session->spaces;
      auto it = std::find(v.begin(), v.end(), sp);
      if (it != v.end())
      {
         v.erase(it);
         delete sp;
      }
   }
   return XR_SUCCESS;
}

XRFN rt_xrGetReferenceSpaceBoundsRect(XrSession, XrReferenceSpaceType, XrExtent2Df* bounds)
{
   if (bounds)
      *bounds = { 3.f, 3.f };
   return XR_SUCCESS;
}

// Pose of a space origin in the (shared) stage/local world frame
XrPosef SpaceWorldPose(const Space* sp, const XrPosef& head)
{
   if (sp->kind == SpaceKind::View)
      return PMul(head, sp->poseInRef);
   return sp->poseInRef; // local == stage == world
}

XRFN rt_xrLocateSpace(XrSpace space, XrSpace baseSpace, XrTime time, XrSpaceLocation* location)
{
   if (location == nullptr)
      return XR_ERROR_VALIDATION_FAILURE;
   auto* sp = reinterpret_cast<Space*>(space);
   auto* base = reinterpret_cast<Space*>(baseSpace);
   if (sp == nullptr || base == nullptr)
      return XR_ERROR_HANDLE_INVALID;
   if (sp->kind == SpaceKind::Action || base->kind == SpaceKind::Action)
   {
      location->locationFlags = 0;
      location->pose = PIdentity();
      return XR_SUCCESS;
   }
   const XrPosef head = HeadPose(GetConfig(), time);
   location->pose = PMul(PInv(SpaceWorldPose(base, head)), SpaceWorldPose(sp, head));
   location->locationFlags = XR_SPACE_LOCATION_ORIENTATION_VALID_BIT | XR_SPACE_LOCATION_POSITION_VALID_BIT | XR_SPACE_LOCATION_ORIENTATION_TRACKED_BIT
      | XR_SPACE_LOCATION_POSITION_TRACKED_BIT;
   return XR_SUCCESS;
}

XRFN rt_xrLocateViews(XrSession session, const XrViewLocateInfo* info, XrViewState* viewState, uint32_t capacity, uint32_t* countOutput, XrView* views)
{
   if (GetSession(session) == nullptr)
      return XR_ERROR_HANDLE_INVALID;
   if (info == nullptr || viewState == nullptr || countOutput == nullptr)
      return XR_ERROR_VALIDATION_FAILURE;
   *countOutput = 2;
   if (capacity == 0)
      return XR_SUCCESS;
   if (capacity < 2 || views == nullptr)
      return XR_ERROR_SIZE_INSUFFICIENT;
   const Config c = GetConfig();
   const XrPosef head = HeadPose(c, info->displayTime);
   auto* base = reinterpret_cast<Space*>(info->space);
   const XrPosef baseWorld = (base && base->kind != SpaceKind::Action) ? SpaceWorldPose(base, head) : PIdentity();
   const XrPosef eye = PMul(PInv(baseWorld), head); // Both eyes share the same pose (mono capture, no parallax)
   const XrFovf fov = HeadFov(c);
   for (uint32_t i = 0; i < 2; i++)
   {
      views[i].pose = eye;
      views[i].fov = fov;
   }
   viewState->viewStateFlags = XR_VIEW_STATE_ORIENTATION_VALID_BIT | XR_VIEW_STATE_POSITION_VALID_BIT | XR_VIEW_STATE_ORIENTATION_TRACKED_BIT | XR_VIEW_STATE_POSITION_TRACKED_BIT;
   return XR_SUCCESS;
}

// ---- Swapchains --------------------------------------------------------------------------------

const std::vector<int64_t> kSwapchainFormats = {
   DXGI_FORMAT_R8G8B8A8_UNORM_SRGB,
   DXGI_FORMAT_B8G8R8A8_UNORM_SRGB,
   DXGI_FORMAT_R8G8B8A8_UNORM,
   DXGI_FORMAT_B8G8R8A8_UNORM,
   DXGI_FORMAT_R16G16B16A16_FLOAT,
   DXGI_FORMAT_D32_FLOAT,
   DXGI_FORMAT_D16_UNORM,
   DXGI_FORMAT_D24_UNORM_S8_UINT,
};

DXGI_FORMAT TypelessFormat(DXGI_FORMAT f)
{
   switch (f)
   {
   case DXGI_FORMAT_R8G8B8A8_UNORM:
   case DXGI_FORMAT_R8G8B8A8_UNORM_SRGB: return DXGI_FORMAT_R8G8B8A8_TYPELESS;
   case DXGI_FORMAT_B8G8R8A8_UNORM:
   case DXGI_FORMAT_B8G8R8A8_UNORM_SRGB: return DXGI_FORMAT_B8G8R8A8_TYPELESS;
   case DXGI_FORMAT_R16G16B16A16_FLOAT: return DXGI_FORMAT_R16G16B16A16_TYPELESS;
   case DXGI_FORMAT_D32_FLOAT: return DXGI_FORMAT_R32_TYPELESS;
   case DXGI_FORMAT_D16_UNORM: return DXGI_FORMAT_R16_TYPELESS;
   case DXGI_FORMAT_D24_UNORM_S8_UINT: return DXGI_FORMAT_R24G8_TYPELESS;
   default: return f;
   }
}

const std::vector<int64_t> kSwapchainFormatsGL = {
   GL_SRGB8_ALPHA8,
   GL_RGBA8,
   GL_RGBA16F,
   GL_RGB10_A2,
   GL_DEPTH_COMPONENT32F,
   GL_DEPTH24_STENCIL8,
   GL_DEPTH_COMPONENT16,
};

XRFN rt_xrEnumerateSwapchainFormats(XrSession session, uint32_t capacity, uint32_t* countOutput, int64_t* formats)
{
   Session* s = GetSession(session);
   return TwoCall(capacity, countOutput, formats, (s && s->gl) ? kSwapchainFormatsGL : kSwapchainFormats);
}

XrResult CreateGLSwapchain(Session* s, const XrSwapchainCreateInfo* ci, Swapchain* sc)
{
   if (wglGetCurrentContext() == nullptr)
   {
      Log("xrCreateSwapchain (GL): no OpenGL context current on this thread");
      return XR_ERROR_RUNTIME_FAILURE;
   }
   const GLint internal = (GLint)ci->format;
   GLenum fmt = GL_RGBA, type = GL_UNSIGNED_BYTE;
   switch (ci->format)
   {
   case GL_RGBA16F: type = GL_FLOAT; break;
   case GL_DEPTH_COMPONENT32F: fmt = GL_DEPTH_COMPONENT; type = GL_FLOAT; break;
   case GL_DEPTH_COMPONENT16: fmt = GL_DEPTH_COMPONENT; type = GL_UNSIGNED_SHORT; break;
   case GL_DEPTH24_STENCIL8: fmt = GL_DEPTH_STENCIL; type = GL_UNSIGNED_INT_24_8; break;
   default: break;
   }
   sc->gl = true;
   sc->glTarget = ci->arraySize > 1 ? GL_TEXTURE_2D_ARRAY : GL_TEXTURE_2D;
   PFN_glTexImage3D pglTexImage3D = nullptr;
   if (sc->glTarget == GL_TEXTURE_2D_ARRAY)
   {
      pglTexImage3D = reinterpret_cast<PFN_glTexImage3D>(reinterpret_cast<void*>(wglGetProcAddress("glTexImage3D")));
      if (pglTexImage3D == nullptr)
         return XR_ERROR_RUNTIME_FAILURE;
   }
   GLint prevBinding = 0;
   glGetIntegerv(sc->glTarget == GL_TEXTURE_2D ? GL_TEXTURE_BINDING_2D : GL_TEXTURE_BINDING_2D_ARRAY, &prevBinding);
   while (glGetError() != GL_NO_ERROR) { }
   const uint32_t mips = std::max(1u, ci->mipCount);
   constexpr int kImageCount = 4;
   sc->glImages.resize(kImageCount);
   glGenTextures(kImageCount, sc->glImages.data());
   for (GLuint tex : sc->glImages)
   {
      glBindTexture(sc->glTarget, tex);
      for (uint32_t m = 0; m < mips; m++)
      {
         const GLsizei w = std::max(1u, ci->width >> m), h = std::max(1u, ci->height >> m);
         if (sc->glTarget == GL_TEXTURE_2D)
            glTexImage2D(GL_TEXTURE_2D, (GLint)m, internal, w, h, 0, fmt, type, nullptr);
         else
            pglTexImage3D(GL_TEXTURE_2D_ARRAY, (GLint)m, internal, w, h, (GLsizei)ci->arraySize, 0, fmt, type, nullptr);
      }
      glTexParameteri(sc->glTarget, GL_TEXTURE_MIN_FILTER, mips > 1 ? GL_LINEAR_MIPMAP_LINEAR : GL_LINEAR);
      glTexParameteri(sc->glTarget, GL_TEXTURE_MAG_FILTER, GL_LINEAR);
      glTexParameteri(sc->glTarget, GL_TEXTURE_MAX_LEVEL, (GLint)mips - 1);
   }
   glBindTexture(sc->glTarget, (GLuint)prevBinding);
   const GLenum err = glGetError();
   if (err != GL_NO_ERROR)
   {
      Log("xrCreateSwapchain (GL): OpenGL error 0x%04X (fmt=0x%04X %ux%u array=%u)", err, (unsigned)ci->format, ci->width, ci->height, ci->arraySize);
      ReleaseSwapchainImages(sc);
      return XR_ERROR_RUNTIME_FAILURE;
   }
   (void)s;
   return XR_SUCCESS;
}

XRFN rt_xrCreateSwapchain(XrSession session, const XrSwapchainCreateInfo* ci, XrSwapchain* swapchain)
{
   std::lock_guard<std::recursive_mutex> lock(g_mutex);
   Session* s = GetSession(session);
   if (s == nullptr)
      return XR_ERROR_HANDLE_INVALID;
   if (ci == nullptr || swapchain == nullptr)
      return XR_ERROR_VALIDATION_FAILURE;
   const auto& supported = s->gl ? kSwapchainFormatsGL : kSwapchainFormats;
   if (std::find(supported.begin(), supported.end(), ci->format) == supported.end())
   {
      Log("xrCreateSwapchain: unsupported format %lld", (long long)ci->format);
      return XR_ERROR_SWAPCHAIN_FORMAT_UNSUPPORTED;
   }
   if (ci->faceCount != 1 || ci->width == 0 || ci->height == 0 || ci->arraySize == 0)
      return XR_ERROR_VALIDATION_FAILURE;

   auto* sc = new Swapchain();
   sc->info = *ci;
   sc->info.next = nullptr;
   if (s->gl)
   {
      const XrResult r = CreateGLSwapchain(s, ci, sc);
      if (XR_FAILED(r))
      {
         delete sc;
         return r;
      }
      s->swapchains.push_back(sc);
      *swapchain = reinterpret_cast<XrSwapchain>(sc);
      Log("xrCreateSwapchain (GL): fmt=0x%04X %ux%u array=%u usage=0x%llx", (unsigned)ci->format, ci->width, ci->height, ci->arraySize, (unsigned long long)ci->usageFlags);
      return XR_SUCCESS;
   }
   D3D11_TEXTURE2D_DESC& d = sc->desc;
   d.Width = ci->width;
   d.Height = ci->height;
   d.MipLevels = std::max(1u, ci->mipCount);
   d.ArraySize = ci->arraySize;
   // typeless so the app may create sRGB / linear / depth views
   d.Format = GetConfig().typeless ? TypelessFormat((DXGI_FORMAT)ci->format) : (DXGI_FORMAT)ci->format;
   d.SampleDesc.Count = std::max(1u, ci->sampleCount);
   d.Usage = D3D11_USAGE_DEFAULT;
   d.BindFlags = 0;
   if (ci->usageFlags & XR_SWAPCHAIN_USAGE_COLOR_ATTACHMENT_BIT)
      d.BindFlags |= D3D11_BIND_RENDER_TARGET;
   if (ci->usageFlags & XR_SWAPCHAIN_USAGE_DEPTH_STENCIL_ATTACHMENT_BIT)
      d.BindFlags |= D3D11_BIND_DEPTH_STENCIL;
   if (ci->usageFlags & XR_SWAPCHAIN_USAGE_SAMPLED_BIT)
      d.BindFlags |= D3D11_BIND_SHADER_RESOURCE;
   if (ci->usageFlags & XR_SWAPCHAIN_USAGE_UNORDERED_ACCESS_BIT)
      d.BindFlags |= D3D11_BIND_UNORDERED_ACCESS;
   d.CPUAccessFlags = 0;
   d.MiscFlags = 0;

   constexpr int kImageCount = 4;
   for (int i = 0; i < kImageCount; i++)
   {
      ID3D11Texture2D* tex = nullptr;
      const HRESULT hr = s->device->CreateTexture2D(&d, nullptr, &tex);
      if (FAILED(hr))
      {
         Log("xrCreateSwapchain: CreateTexture2D failed hr=0x%08lX (fmt=%d %ux%u array=%u)", (unsigned long)hr, (int)ci->format, ci->width, ci->height, ci->arraySize);
         for (ID3D11Texture2D* t : sc->images)
            t->Release();
         delete sc;
         return XR_ERROR_RUNTIME_FAILURE;
      }
      sc->images.push_back(tex);
   }
   s->swapchains.push_back(sc);
   *swapchain = reinterpret_cast<XrSwapchain>(sc);
   Log("xrCreateSwapchain: fmt=%d %ux%u array=%u samples=%u usage=0x%llx", (int)ci->format, ci->width, ci->height, ci->arraySize, ci->sampleCount,
      (unsigned long long)ci->usageFlags);
   return XR_SUCCESS;
}

XRFN rt_xrDestroySwapchain(XrSwapchain swapchain)
{
   std::lock_guard<std::recursive_mutex> lock(g_mutex);
   auto* sc = reinterpret_cast<Swapchain*>(swapchain);
   if (g_session)
   {
      auto& v = g_session->swapchains;
      auto it = std::find(v.begin(), v.end(), sc);
      if (it != v.end())
      {
         v.erase(it);
         if (g_session->pendingSwapchain == sc)
         {
            g_session->pending = false;
            g_session->pendingSwapchain = nullptr;
         }
         ReleaseSwapchainImages(sc);
         delete sc;
      }
   }
   return XR_SUCCESS;
}

XRFN rt_xrEnumerateSwapchainImages(XrSwapchain swapchain, uint32_t capacity, uint32_t* countOutput, XrSwapchainImageBaseHeader* images)
{
   auto* sc = reinterpret_cast<Swapchain*>(swapchain);
   if (sc == nullptr || countOutput == nullptr)
      return XR_ERROR_VALIDATION_FAILURE;
   const uint32_t n = sc->Count();
   *countOutput = n;
   if (capacity == 0)
      return XR_SUCCESS;
   if (capacity < n || images == nullptr)
      return XR_ERROR_SIZE_INSUFFICIENT;
   if (sc->gl)
   {
      if (images[0].type != XR_TYPE_SWAPCHAIN_IMAGE_OPENGL_KHR)
         return XR_ERROR_VALIDATION_FAILURE;
      auto* gli = reinterpret_cast<XrSwapchainImageOpenGLKHR*>(images);
      for (uint32_t i = 0; i < n; i++)
         gli[i].image = sc->glImages[i];
      return XR_SUCCESS;
   }
   if (images[0].type != XR_TYPE_SWAPCHAIN_IMAGE_D3D11_KHR)
      return XR_ERROR_VALIDATION_FAILURE;
   auto* d3d = reinterpret_cast<XrSwapchainImageD3D11KHR*>(images);
   for (uint32_t i = 0; i < n; i++)
      d3d[i].texture = sc->images[i];
   return XR_SUCCESS;
}

XRFN rt_xrAcquireSwapchainImage(XrSwapchain swapchain, const XrSwapchainImageAcquireInfo*, uint32_t* index)
{
   std::lock_guard<std::recursive_mutex> lock(g_mutex);
   auto* sc = reinterpret_cast<Swapchain*>(swapchain);
   if (sc == nullptr || index == nullptr)
      return XR_ERROR_VALIDATION_FAILURE;
   if (sc->acquired.size() >= sc->Count())
      return XR_ERROR_CALL_ORDER_INVALID;
   *index = sc->nextAcquire;
   sc->acquired.push_back(sc->nextAcquire);
   sc->nextAcquire = (sc->nextAcquire + 1) % sc->Count();
   return XR_SUCCESS;
}

XRFN rt_xrWaitSwapchainImage(XrSwapchain, const XrSwapchainImageWaitInfo*) { return XR_SUCCESS; }

XRFN rt_xrReleaseSwapchainImage(XrSwapchain swapchain, const XrSwapchainImageReleaseInfo*)
{
   std::lock_guard<std::recursive_mutex> lock(g_mutex);
   auto* sc = reinterpret_cast<Swapchain*>(swapchain);
   if (sc == nullptr)
      return XR_ERROR_VALIDATION_FAILURE;
   if (sc->acquired.empty())
      return XR_ERROR_CALL_ORDER_INVALID;
   sc->lastReleased = (int)sc->acquired.front();
   sc->acquired.pop_front();
   return XR_SUCCESS;
}

// ---- Frame loop --------------------------------------------------------------------------------

XRFN rt_xrWaitFrame(XrSession session, const XrFrameWaitInfo*, XrFrameState* frameState)
{
   if (frameState == nullptr)
      return XR_ERROR_VALIDATION_FAILURE;
   XrTime target;
   XrDuration period;
   {
      std::lock_guard<std::recursive_mutex> lock(g_mutex);
      Session* s = GetSession(session);
      if (s == nullptr)
         return XR_ERROR_HANDLE_INVALID;
      if (!s->running)
         return XR_ERROR_SESSION_NOT_RUNNING;
      MaybeReloadConfig();
      period = (XrDuration)(1e9 / GetConfig().fps);
      const XrTime now = NowXrTime();
      if (s->nextFrameTime < now - period)
         s->nextFrameTime = now; // we fell behind: resync
      target = s->nextFrameTime;
      s->nextFrameTime += period;
   }
   // Throttle outside of the lock
   for (;;)
   {
      const XrTime now = NowXrTime();
      if (now >= target)
         break;
      const XrDuration remainMs = (target - now) / 1000000;
      Sleep(remainMs > 1 ? (DWORD)(remainMs - 1) : 0);
   }
   std::lock_guard<std::recursive_mutex> lock(g_mutex);
   Session* s = GetSession(session);
   if (s == nullptr)
      return XR_ERROR_HANDLE_INVALID;
   frameState->predictedDisplayTime = target + period;
   frameState->predictedDisplayPeriod = period;
   frameState->shouldRender = (s->state == XR_SESSION_STATE_VISIBLE || s->state == XR_SESSION_STATE_FOCUSED) ? XR_TRUE : XR_FALSE;
   return XR_SUCCESS;
}

XRFN rt_xrBeginFrame(XrSession session, const XrFrameBeginInfo*)
{
   return GetSession(session) ? XR_SUCCESS : XR_ERROR_HANDLE_INVALID;
}

// Video mode, called from xrEndFrame (g_mutex held)
XrResult VideoEndFrame(Session* s, const XrFrameEndInfo* info, const Config& cfg, XrTime now, double elapsed, bool busy)
{
   static ULONGLONG armedAt = 0;
   // 1. After the alignment, move the camera to the start of the swing and let it settle
   if (!g_orbitArmed.load() && !busy && GetTickCount64() >= g_neutralUntil.load() + 500)
   {
      g_orbitArmed = true;
      armedAt = GetTickCount64();
      Log("Video: camera moved to the start of the swing (%.1f deg)", -cfg.orbitDeg);
   }
   // 2. Start recording after Delay seconds. With a started game, the 'keys at start' (e.g. plunger) are sent
   //    first and the recording begins as soon as they are released, so the ball moves during the video.
   const bool ready = !s->videoStarted && g_orbitArmed.load() && elapsed >= cfg.delay && GetTickCount64() >= armedAt + 1000;
   const bool useKeys = cfg.videoStartGame && !Trim(cfg.videoKeys).empty();
   if (ready && !busy && useKeys && !s->videoKeysSent)
   {
      s->videoKeysSent = true;
      Log("Video: sending keys at start '%s'", Narrow(cfg.videoKeys).c_str());
      TriggerKeySequence(cfg.videoKeys);
   }
   // (while these keys are sent, 'busy' is true because the key sequence is running: not checked here)
   if (ready && (useKeys ? (s->videoKeysSent && g_sequenceDoneAt.load() != 0) : !busy))
   {
      const XrCompositionLayerProjectionView* view = nullptr;
      for (uint32_t i = 0; i < info->layerCount && view == nullptr; i++)
      {
         const XrCompositionLayerBaseHeader* layer = info->layers[i];
         if (layer && layer->type == XR_TYPE_COMPOSITION_LAYER_PROJECTION && reinterpret_cast<const XrCompositionLayerProjection*>(layer)->viewCount > 0)
            view = &reinterpret_cast<const XrCompositionLayerProjection*>(layer)->views[0];
      }
      auto* sc = view ? reinterpret_cast<Swapchain*>(view->subImage.swapchain) : nullptr;
      if (sc != nullptr && sc->lastReleased >= 0)
      {
         s->encoder = new VideoEncoder();
         const UINT w = (UINT)std::max(2, view->subImage.imageRect.extent.width) & ~1u;
         const UINT h = (UINT)std::max(2, view->subImage.imageRect.extent.height) & ~1u;
         if (!s->encoder->Start(cfg.output, w, h, cfg.videoFps, cfg.videoSeconds,
                std::filesystem::path(cfg.output).extension() == L".ogv" ? cfg.ogvBitrate : cfg.videoBitrate, cfg.videoHardware))
         {
            Log("Video: encoder could not be started, terminating process.");
            TerminateProcess(GetCurrentProcess(), 2);
         }
         s->videoStarted = true;
         // This frame was rendered with the camera at the start of the swing: it becomes time 0
         g_videoStart = (int64_t)info->displayTime;
      }
   }
   // 3. Schedule a readback for every frame of the video (read two frames later, like pictures)
   if (s->videoStarted && !s->videoScheduled)
   {
      const double t = (double)((int64_t)info->displayTime - g_videoStart.load()) / 1e9;
      if (t > cfg.videoSeconds + 0.5 / cfg.videoFps)
      {
         s->videoScheduled = true;
      }
      else
      {
         for (uint32_t i = 0; i < info->layerCount; i++)
         {
            const XrCompositionLayerBaseHeader* layer = info->layers[i];
            if (layer == nullptr || layer->type != XR_TYPE_COMPOSITION_LAYER_PROJECTION)
               continue;
            auto* proj = reinterpret_cast<const XrCompositionLayerProjection*>(layer);
            if (proj->viewCount == 0)
               continue;
            const XrCompositionLayerProjectionView& v = proj->views[0];
            auto* sc = reinterpret_cast<Swapchain*>(v.subImage.swapchain);
            if (sc == nullptr || sc->lastReleased < 0)
               continue;
            s->videoPending.push_back({ s->frameIndex, sc, sc->lastReleased, v.subImage.imageArrayIndex, v.subImage.imageRect, std::max(0.0, t) });
            break;
         }
      }
   }
   // 4. Read back the frames that are old enough and hand them to the encoder
   while (!s->videoPending.empty() && s->frameIndex >= s->videoPending.front().frame + 2)
   {
      const Session::VideoGrab g = s->videoPending.front();
      std::vector<uint8_t> bgra;
      UINT w = 0, h = 0;
      bool retry = false;
      const bool ok = GrabFrame(s, g.swapchain, (uint32_t)g.image, g.arrayIndex, g.rect, cfg, bgra, w, h, retry);
      if (retry)
         break; // OpenGL context not current on this thread: try again next frame
      s->videoPending.pop_front();
      if (ok)
      {
         // The encoder expects even dimensions
         const UINT ew = w & ~1u, eh = h & ~1u;
         if (ew != w || eh != h)
         {
            std::vector<uint8_t> cropped((size_t)ew * eh * 4);
            for (UINT y = 0; y < eh; y++)
               memcpy(cropped.data() + (size_t)y * ew * 4, bgra.data() + (size_t)y * w * 4, (size_t)ew * 4);
            bgra.swap(cropped);
         }
         s->encoder->Push(std::move(bgra), g.time);
      }
   }
   // 5. Done: close the file and end VPX
   if (s->videoScheduled && s->videoPending.empty() && s->encoder != nullptr)
   {
      const bool ok = s->encoder->Finish();
      delete s->encoder;
      s->encoder = nullptr;
      if (cfg.exitAfter)
      {
         Log("Video done (%s), terminating process.", ok ? "ok" : "failed");
         TerminateProcess(GetCurrentProcess(), ok ? 0 : 2);
      }
   }
   (void)now;
   return XR_SUCCESS;
}

XRFN rt_xrEndFrame(XrSession session, const XrFrameEndInfo* info)
{
   std::lock_guard<std::recursive_mutex> lock(g_mutex);
   Session* s = GetSession(session);
   if (s == nullptr)
      return XR_ERROR_HANDLE_INVALID;
   if (info == nullptr)
      return XR_ERROR_VALIDATION_FAILURE;
   s->frameIndex++;
   const Config cfg = GetConfig();
   const XrTime now = NowXrTime();
   const double elapsed = (double)(now - s->beginTime) / 1e9;

   // Align the table to the (neutral) head pose once, like pressing 'Align VR view' in VPX
   // Order: start a game first (credits + start, so the playfield is lit), then align the table ONCE
   // (VPX is responsive and focused by then), then wait and capture. Without a game start, the table is
   // aligned once after RecenterAt seconds. RecenterAt = 0 disables the alignment.
   const bool useSequence = cfg.gameStartAt > 0.f && !Trim(cfg.keySequence).empty();
   if (useSequence && !s->sequenceSent && elapsed >= cfg.gameStartAt)
   {
      s->sequenceSent = true;
      TriggerKeySequence(cfg.keySequence);
   }
   const ULONGLONG seqDone = g_sequenceDoneAt.load();
   const bool sequenceFinished = !useSequence || (s->sequenceSent && seqDone != 0);
   const bool wantAlign = cfg.recenterAt > 0.f;
   if (wantAlign && !s->recentered && sequenceFinished && (useSequence || elapsed >= cfg.recenterAt) && !g_recenterInFlight.load())
   {
      s->recentered = true;
      TriggerRecenter(cfg.recenterScanCode);
   }
   // Manual 'Align table now' from the Setup window
   if (g_recenterRequested.exchange(false))
   {
      Log("Align table requested by Setup");
      TriggerRecenter(cfg.recenterScanCode);
   }
   const bool recenterBusy = g_recenterInFlight.load() || GetTickCount64() < g_neutralUntil.load() + 500 || (wantAlign && !s->recentered);
   const bool sequenceBusy = useSequence && (!sequenceFinished || GetTickCount64() < seqDone + (ULONGLONG)(cfg.afterSequenceWait * 1000.f));

   if (cfg.video)
      return VideoEndFrame(s, info, cfg, now, elapsed, recenterBusy || sequenceBusy || (wantAlign && !s->recentered));

   // Is it time to grab a frame ?
   bool wantCapture = false;
   if (cfg.tune)
      wantCapture = elapsed >= std::min(cfg.delay, 6.f) && (double)(now - s->lastTuneCapture) / 1e9 >= cfg.tuneInterval;
   else
      wantCapture = !s->captured && elapsed >= cfg.delay;

   if (wantCapture && !s->pending && !recenterBusy && !sequenceBusy)
   {
      for (uint32_t i = 0; i < info->layerCount; i++)
      {
         const XrCompositionLayerBaseHeader* layer = info->layers[i];
         if (layer == nullptr || layer->type != XR_TYPE_COMPOSITION_LAYER_PROJECTION)
            continue;
         auto* proj = reinterpret_cast<const XrCompositionLayerProjection*>(layer);
         if (proj->viewCount == 0)
            continue;
         const XrCompositionLayerProjectionView& v = proj->views[0];
         auto* sc = reinterpret_cast<Swapchain*>(v.subImage.swapchain);
         if (sc == nullptr || sc->lastReleased < 0)
            continue;
         // The image released this frame may still be in flight on the application render thread:
         // remember it and read it back two frames later (it is not re-acquired before 4 frames).
         s->pending = true;
         s->pendingFrame = s->frameIndex;
         s->pendingSwapchain = sc;
         s->pendingImage = sc->lastReleased;
         s->pendingArrayIndex = v.subImage.imageArrayIndex;
         s->pendingRect = v.subImage.imageRect;
         break;
      }
   }

   if (s->pending && s->frameIndex >= s->pendingFrame + 2)
   {
      bool retry = false;
      const bool ok = CaptureImage(s, s->pendingSwapchain, (uint32_t)s->pendingImage, s->pendingArrayIndex, s->pendingRect, cfg, retry);
      if (retry)
      {
         // OpenGL: no context current on this thread, try again on the next frame
         static int retries = 0;
         if (++retries % 120 == 1)
            Log("Capture: no OpenGL context current in xrEndFrame, retrying");
         return XR_SUCCESS;
      }
      s->pending = false;
      s->lastTuneCapture = now;
      if (!cfg.tune)
      {
         s->captured = true;
         if (cfg.exitAfter)
         {
            Log("Capture done (%s), terminating process.", ok ? "ok" : "failed");
            TerminateProcess(GetCurrentProcess(), ok ? 0 : 2);
         }
      }
   }
   return XR_SUCCESS;
}

// ---- Time conversion -----------------------------------------------------------------------------

XRFN rt_xrConvertWin32PerformanceCounterToTimeKHR(XrInstance, const LARGE_INTEGER* pc, XrTime* time)
{
   if (pc == nullptr || time == nullptr)
      return XR_ERROR_VALIDATION_FAILURE;
   *time = QpcToXrTime(pc->QuadPart);
   return XR_SUCCESS;
}

XRFN rt_xrConvertTimeToWin32PerformanceCounterKHR(XrInstance, XrTime time, LARGE_INTEGER* pc)
{
   if (pc == nullptr)
      return XR_ERROR_VALIDATION_FAILURE;
   pc->QuadPart = XrTimeToQpc(time);
   return XR_SUCCESS;
}

// ---- Input (no controllers: everything inactive) --------------------------------------------------

XRFN rt_xrStringToPath(XrInstance, const char* pathString, XrPath* path)
{
   std::lock_guard<std::recursive_mutex> lock(g_mutex);
   if (pathString == nullptr || path == nullptr)
      return XR_ERROR_VALIDATION_FAILURE;
   auto& v = g_instance.paths;
   for (size_t i = 0; i < v.size(); i++)
      if (v[i] == pathString)
      {
         *path = (XrPath)(i + 1);
         return XR_SUCCESS;
      }
   v.emplace_back(pathString);
   *path = (XrPath)v.size();
   return XR_SUCCESS;
}

XRFN rt_xrPathToString(XrInstance, XrPath path, uint32_t capacity, uint32_t* countOutput, char* buffer)
{
   std::lock_guard<std::recursive_mutex> lock(g_mutex);
   if (path == XR_NULL_PATH || path > g_instance.paths.size())
      return XR_ERROR_PATH_INVALID;
   const std::string& str = g_instance.paths[(size_t)path - 1];
   const uint32_t n = (uint32_t)str.size() + 1;
   if (countOutput == nullptr)
      return XR_ERROR_VALIDATION_FAILURE;
   *countOutput = n;
   if (capacity == 0)
      return XR_SUCCESS;
   if (capacity < n || buffer == nullptr)
      return XR_ERROR_SIZE_INSUFFICIENT;
   memcpy(buffer, str.c_str(), n);
   return XR_SUCCESS;
}

struct DummyObject
{
   int dummy;
};

XRFN rt_xrCreateActionSet(XrInstance, const XrActionSetCreateInfo*, XrActionSet* actionSet)
{
   *actionSet = reinterpret_cast<XrActionSet>(new DummyObject {});
   return XR_SUCCESS;
}
XRFN rt_xrDestroyActionSet(XrActionSet actionSet)
{
   delete reinterpret_cast<DummyObject*>(actionSet);
   return XR_SUCCESS;
}
XRFN rt_xrCreateAction(XrActionSet, const XrActionCreateInfo*, XrAction* action)
{
   *action = reinterpret_cast<XrAction>(new DummyObject {});
   return XR_SUCCESS;
}
XRFN rt_xrDestroyAction(XrAction action)
{
   delete reinterpret_cast<DummyObject*>(action);
   return XR_SUCCESS;
}
XRFN rt_xrSuggestInteractionProfileBindings(XrInstance, const XrInteractionProfileSuggestedBinding*) { return XR_SUCCESS; }
XRFN rt_xrAttachSessionActionSets(XrSession, const XrSessionActionSetsAttachInfo*) { return XR_SUCCESS; }
XRFN rt_xrGetCurrentInteractionProfile(XrSession, XrPath, XrInteractionProfileState* state)
{
   if (state)
      state->interactionProfile = XR_NULL_PATH;
   return XR_SUCCESS;
}
XRFN rt_xrGetActionStateBoolean(XrSession, const XrActionStateGetInfo*, XrActionStateBoolean* state)
{
   state->currentState = XR_FALSE;
   state->changedSinceLastSync = XR_FALSE;
   state->lastChangeTime = 0;
   state->isActive = XR_FALSE;
   return XR_SUCCESS;
}
XRFN rt_xrGetActionStateFloat(XrSession, const XrActionStateGetInfo*, XrActionStateFloat* state)
{
   state->currentState = 0.f;
   state->changedSinceLastSync = XR_FALSE;
   state->lastChangeTime = 0;
   state->isActive = XR_FALSE;
   return XR_SUCCESS;
}
XRFN rt_xrGetActionStateVector2f(XrSession, const XrActionStateGetInfo*, XrActionStateVector2f* state)
{
   state->currentState = { 0.f, 0.f };
   state->changedSinceLastSync = XR_FALSE;
   state->lastChangeTime = 0;
   state->isActive = XR_FALSE;
   return XR_SUCCESS;
}
XRFN rt_xrGetActionStatePose(XrSession, const XrActionStateGetInfo*, XrActionStatePose* state)
{
   state->isActive = XR_FALSE;
   return XR_SUCCESS;
}
XRFN rt_xrSyncActions(XrSession, const XrActionsSyncInfo*) { return XR_SUCCESS; }
XRFN rt_xrEnumerateBoundSourcesForAction(XrSession, const XrBoundSourcesForActionEnumerateInfo*, uint32_t, uint32_t* countOutput, XrPath*)
{
   if (countOutput)
      *countOutput = 0;
   return XR_SUCCESS;
}
XRFN rt_xrGetInputSourceLocalizedName(XrSession, const XrInputSourceLocalizedNameGetInfo*, uint32_t capacity, uint32_t* countOutput, char* buffer)
{
   if (countOutput)
      *countOutput = 1;
   if (capacity >= 1 && buffer)
      buffer[0] = 0;
   return XR_SUCCESS;
}
XRFN rt_xrApplyHapticFeedback(XrSession, const XrHapticActionInfo*, const XrHapticBaseHeader*) { return XR_SUCCESS; }
XRFN rt_xrStopHapticFeedback(XrSession, const XrHapticActionInfo*) { return XR_SUCCESS; }

// ---- Dispatch ---------------------------------------------------------------------------------------

const std::unordered_map<std::string, PFN_xrVoidFunction>& FunctionTable()
{
#define RT_FN(name) { #name, reinterpret_cast<PFN_xrVoidFunction>(rt_##name) }
   static const std::unordered_map<std::string, PFN_xrVoidFunction> table = {
      RT_FN(xrGetInstanceProcAddr),
      RT_FN(xrEnumerateApiLayerProperties),
      RT_FN(xrEnumerateInstanceExtensionProperties),
      RT_FN(xrCreateInstance),
      RT_FN(xrDestroyInstance),
      RT_FN(xrGetInstanceProperties),
      RT_FN(xrPollEvent),
      RT_FN(xrResultToString),
      RT_FN(xrStructureTypeToString),
      RT_FN(xrGetSystem),
      RT_FN(xrGetSystemProperties),
      RT_FN(xrEnumerateEnvironmentBlendModes),
      RT_FN(xrCreateSession),
      RT_FN(xrDestroySession),
      RT_FN(xrEnumerateReferenceSpaces),
      RT_FN(xrCreateReferenceSpace),
      RT_FN(xrGetReferenceSpaceBoundsRect),
      RT_FN(xrCreateActionSpace),
      RT_FN(xrLocateSpace),
      RT_FN(xrDestroySpace),
      RT_FN(xrEnumerateViewConfigurations),
      RT_FN(xrGetViewConfigurationProperties),
      RT_FN(xrEnumerateViewConfigurationViews),
      RT_FN(xrEnumerateSwapchainFormats),
      RT_FN(xrCreateSwapchain),
      RT_FN(xrDestroySwapchain),
      RT_FN(xrEnumerateSwapchainImages),
      RT_FN(xrAcquireSwapchainImage),
      RT_FN(xrWaitSwapchainImage),
      RT_FN(xrReleaseSwapchainImage),
      RT_FN(xrBeginSession),
      RT_FN(xrEndSession),
      RT_FN(xrRequestExitSession),
      RT_FN(xrWaitFrame),
      RT_FN(xrBeginFrame),
      RT_FN(xrEndFrame),
      RT_FN(xrLocateViews),
      RT_FN(xrStringToPath),
      RT_FN(xrPathToString),
      RT_FN(xrCreateActionSet),
      RT_FN(xrDestroyActionSet),
      RT_FN(xrCreateAction),
      RT_FN(xrDestroyAction),
      RT_FN(xrSuggestInteractionProfileBindings),
      RT_FN(xrAttachSessionActionSets),
      RT_FN(xrGetCurrentInteractionProfile),
      RT_FN(xrGetActionStateBoolean),
      RT_FN(xrGetActionStateFloat),
      RT_FN(xrGetActionStateVector2f),
      RT_FN(xrGetActionStatePose),
      RT_FN(xrSyncActions),
      RT_FN(xrEnumerateBoundSourcesForAction),
      RT_FN(xrGetInputSourceLocalizedName),
      RT_FN(xrApplyHapticFeedback),
      RT_FN(xrStopHapticFeedback),
      RT_FN(xrGetD3D11GraphicsRequirementsKHR),
      RT_FN(xrGetOpenGLGraphicsRequirementsKHR),
      RT_FN(xrConvertWin32PerformanceCounterToTimeKHR),
      RT_FN(xrConvertTimeToWin32PerformanceCounterKHR),
   };
#undef RT_FN
   return table;
}

XRFN rt_xrGetInstanceProcAddr(XrInstance, const char* name, PFN_xrVoidFunction* function)
{
   if (name == nullptr || function == nullptr)
      return XR_ERROR_VALIDATION_FAILURE;
   const auto& table = FunctionTable();
   const auto it = table.find(name);
   if (it == table.end())
   {
      *function = nullptr;
      // The OpenXR loader asks for every known function, so this is only logged on request
      static const bool verbose = !GetEnvW(L"VPXCAPTURE_VERBOSE").empty();
      if (verbose)
         Log("xrGetInstanceProcAddr: unsupported function %s", name);
      return XR_ERROR_FUNCTION_UNSUPPORTED;
   }
   *function = it->second;
   return XR_SUCCESS;
}

} // namespace

// =============================================================================================
// Loader entry point
// =============================================================================================

extern "C" __declspec(dllexport) XRAPI_ATTR XrResult XRAPI_CALL xrNegotiateLoaderRuntimeInterface(const XrNegotiateLoaderInfo* loaderInfo, XrNegotiateRuntimeRequest* runtimeRequest)
{
   if (loaderInfo == nullptr || runtimeRequest == nullptr || loaderInfo->structType != XR_LOADER_INTERFACE_STRUCT_LOADER_INFO
      || loaderInfo->structVersion != XR_LOADER_INFO_STRUCT_VERSION || runtimeRequest->structType != XR_LOADER_INTERFACE_STRUCT_RUNTIME_REQUEST
      || runtimeRequest->structVersion != XR_RUNTIME_INFO_STRUCT_VERSION)
      return XR_ERROR_INITIALIZATION_FAILED;
   if (loaderInfo->minInterfaceVersion > XR_CURRENT_LOADER_RUNTIME_VERSION || loaderInfo->maxInterfaceVersion < XR_CURRENT_LOADER_RUNTIME_VERSION)
      return XR_ERROR_INITIALIZATION_FAILED;
   runtimeRequest->runtimeInterfaceVersion = XR_CURRENT_LOADER_RUNTIME_VERSION;
   runtimeRequest->runtimeApiVersion = std::min<XrVersion>(XR_CURRENT_API_VERSION, loaderInfo->maxApiVersion);
   runtimeRequest->getInstanceProcAddr = rt_xrGetInstanceProcAddr;
   Log("VPX Capture Runtime v07 - loader negotiation OK");
   return XR_SUCCESS;
}

BOOL WINAPI DllMain(HINSTANCE hinst, DWORD reason, LPVOID)
{
   if (reason == DLL_PROCESS_ATTACH)
   {
      DisableThreadLibraryCalls(hinst);
      QueryPerformanceFrequency(&g_qpcFreq);
      wchar_t path[MAX_PATH * 2] {};
      GetModuleFileNameW(hinst, path, (DWORD)std::size(path));
      g_moduleDir = fs::path(path).parent_path().wstring();
      g_iniPath = GetEnvW(L"VPXCAPTURE_INI");
      if (g_iniPath.empty())
         g_iniPath = g_moduleDir + L"\\vpxcapture.ini";
      WIN32_FILE_ATTRIBUTE_DATA attr;
      if (GetFileAttributesExW(g_iniPath.c_str(), GetFileExInfoStandard, &attr))
         g_iniTime = attr.ftLastWriteTime;
   }
   return TRUE;
}
