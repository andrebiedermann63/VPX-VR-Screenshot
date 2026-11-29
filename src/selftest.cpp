// SelfTest for the VPX capture runtime: walks through the same OpenXR call sequence as
// Visual Pinball X 10.8.1 (D3D11 backend) using a real D3D11 device, clears the eye images
// to a test pattern and checks that a PNG is written. Does not need VPX nor a headset.
// License: MIT

#ifndef WIN32_LEAN_AND_MEAN
#define WIN32_LEAN_AND_MEAN
#endif
#ifndef NOMINMAX
#define NOMINMAX
#endif
#include <windows.h>
#include <d3d11.h>
#include <dxgi1_2.h>

#define XR_USE_PLATFORM_WIN32
#define XR_USE_GRAPHICS_API_D3D11
#include <openxr/openxr.h>
#include <openxr/openxr_platform.h>
#include <openxr/openxr_loader_negotiation.h>

#include <cstdio>
#include <filesystem>
#include <string>
#include <vector>

static PFN_xrGetInstanceProcAddr gipa = nullptr;
static XrInstance g_inst = XR_NULL_HANDLE;

template <typename T> T Fn(const char* name)
{
   PFN_xrVoidFunction f = nullptr;
   gipa(g_inst, name, &f);
   if (f == nullptr)
      printf("  ! missing function %s\n", name);
   return reinterpret_cast<T>(f);
}

#define CHECK(x)                                                                                                                                                                             \
   do                                                                                                                                                                                        \
   {                                                                                                                                                                                         \
      XrResult r_ = (x);                                                                                                                                                                     \
      if (XR_FAILED(r_))                                                                                                                                                                     \
      {                                                                                                                                                                                      \
         printf("ERROR: %s -> %d\n", #x, (int)r_);                                                                                                                                         \
         return 1;                                                                                                                                                                           \
      }                                                                                                                                                                                      \
   } while (0)

static bool g_noPause = false;
static int RunTest(int argc, wchar_t** argv)
{
   namespace fs = std::filesystem;
   wchar_t exePath[MAX_PATH * 2] {};
   GetModuleFileNameW(nullptr, exePath, MAX_PATH * 2);
   const fs::path dir = fs::path(exePath).parent_path();
   const fs::path dll = dir / L"vpx_xr_capture.dll";
   bool noPause = false;
   bool video = false;
   bool ogv = false;
   fs::path png = dir / L"selftest.png";
   for (int i = 1; i < argc; i++)
   {
      if (_wcsicmp(argv[i], L"/nopause") == 0)
         noPause = true;
      else if (_wcsicmp(argv[i], L"/video") == 0)
         video = true;
      else if (_wcsicmp(argv[i], L"/ogv") == 0)
         video = ogv = true;
      else
         png = argv[i];
   }
   if (video && png == dir / L"selftest.png")
      png = dir / (ogv ? L"selftest.ogv" : L"selftest.mp4");
   g_noPause = noPause;
   std::error_code ec;
   fs::remove(png, ec);

   SetEnvironmentVariableW(L"VPXCAPTURE_OUT", png.c_str());
   SetEnvironmentVariableW(L"VPXCAPTURE_DELAY", L"1");
   SetEnvironmentVariableW(L"VPXCAPTURE_EXIT", L"0");
   SetEnvironmentVariableW(L"VPXCAPTURE_TUNE", L"0");
   SetEnvironmentVariableW(L"VPXCAPTURE_RECENTER", L"0");  // no VPX here: no table alignment
   SetEnvironmentVariableW(L"VPXCAPTURE_GAMESTART", L"0"); // and no game start keys
   SetEnvironmentVariableW(L"VPXCAPTURE_MODE", video ? L"video" : L"picture");

   printf("VPX Capture Runtime - self test\n");
   HMODULE mod = LoadLibraryW(dll.c_str());
   if (!mod)
   {
      printf("ERROR: could not load %ls (error %lu)\n", dll.c_str(), GetLastError());
      return 1;
   }
   auto negotiate = reinterpret_cast<PFN_xrNegotiateLoaderRuntimeInterface>(reinterpret_cast<void*>(GetProcAddress(mod, "xrNegotiateLoaderRuntimeInterface")));
   if (!negotiate)
   {
      printf("ERROR: xrNegotiateLoaderRuntimeInterface missing\n");
      return 1;
   }
   XrNegotiateLoaderInfo li { XR_LOADER_INTERFACE_STRUCT_LOADER_INFO, XR_LOADER_INFO_STRUCT_VERSION, sizeof(XrNegotiateLoaderInfo), 1, XR_CURRENT_LOADER_RUNTIME_VERSION,
      XR_MAKE_VERSION(1, 0, 0), XR_CURRENT_API_VERSION };
   XrNegotiateRuntimeRequest rr { XR_LOADER_INTERFACE_STRUCT_RUNTIME_REQUEST, XR_RUNTIME_INFO_STRUCT_VERSION, sizeof(XrNegotiateRuntimeRequest) };
   CHECK(negotiate(&li, &rr));
   gipa = rr.getInstanceProcAddr;
   printf("[ok] loader negotiation\n");

   const char* exts[] = { XR_KHR_D3D11_ENABLE_EXTENSION_NAME, XR_KHR_COMPOSITION_LAYER_DEPTH_EXTENSION_NAME, XR_KHR_WIN32_CONVERT_PERFORMANCE_COUNTER_TIME_EXTENSION_NAME };
   XrInstanceCreateInfo ici { XR_TYPE_INSTANCE_CREATE_INFO };
   strcpy_s(ici.applicationInfo.applicationName, "VPX Capture SelfTest");
   ici.applicationInfo.apiVersion = XR_MAKE_VERSION(1, 0, 0);
   ici.enabledExtensionCount = 3;
   ici.enabledExtensionNames = exts;
   CHECK(Fn<PFN_xrCreateInstance>("xrCreateInstance")(&ici, &g_inst));

   XrSystemGetInfo sgi { XR_TYPE_SYSTEM_GET_INFO };
   sgi.formFactor = XR_FORM_FACTOR_HEAD_MOUNTED_DISPLAY;
   XrSystemId sys = XR_NULL_SYSTEM_ID;
   CHECK(Fn<PFN_xrGetSystem>("xrGetSystem")(g_inst, &sgi, &sys));

   uint32_t vcount = 0;
   auto enumViews = Fn<PFN_xrEnumerateViewConfigurationViews>("xrEnumerateViewConfigurationViews");
   CHECK(enumViews(g_inst, sys, XR_VIEW_CONFIGURATION_TYPE_PRIMARY_STEREO, 0, &vcount, nullptr));
   std::vector<XrViewConfigurationView> vcv(vcount, { XR_TYPE_VIEW_CONFIGURATION_VIEW });
   CHECK(enumViews(g_inst, sys, XR_VIEW_CONFIGURATION_TYPE_PRIMARY_STEREO, vcount, &vcount, vcv.data()));
   const uint32_t W = vcv[0].recommendedImageRectWidth, H = vcv[0].recommendedImageRectHeight;
   printf("[ok] virtual headset: %ux%u per eye\n", W, H);

   XrGraphicsRequirementsD3D11KHR req { XR_TYPE_GRAPHICS_REQUIREMENTS_D3D11_KHR };
   CHECK(Fn<PFN_xrGetD3D11GraphicsRequirementsKHR>("xrGetD3D11GraphicsRequirementsKHR")(g_inst, sys, &req));

   IDXGIFactory1* factory = nullptr;
   CreateDXGIFactory1(IID_PPV_ARGS(&factory));
   IDXGIAdapter1* adapter = nullptr;
   for (UINT i = 0; factory && factory->EnumAdapters1(i, &adapter) != DXGI_ERROR_NOT_FOUND; i++)
   {
      DXGI_ADAPTER_DESC1 d;
      adapter->GetDesc1(&d);
      if (memcmp(&d.AdapterLuid, &req.adapterLuid, sizeof(LUID)) == 0)
         break;
      adapter->Release();
      adapter = nullptr;
   }
   ID3D11Device* dev = nullptr;
   ID3D11DeviceContext* ctx = nullptr;
   D3D_FEATURE_LEVEL fl = req.minFeatureLevel;
   if (FAILED(D3D11CreateDevice(adapter, adapter ? D3D_DRIVER_TYPE_UNKNOWN : D3D_DRIVER_TYPE_HARDWARE, nullptr, 0, &fl, 1, D3D11_SDK_VERSION, &dev, nullptr, &ctx)))
   {
      printf("ERROR: could not create a D3D11 device\n");
      return 1;
   }
   printf("[ok] D3D11 device\n");

   XrGraphicsBindingD3D11KHR gb { XR_TYPE_GRAPHICS_BINDING_D3D11_KHR };
   gb.device = dev;
   XrSessionCreateInfo sci { XR_TYPE_SESSION_CREATE_INFO };
   sci.next = &gb;
   sci.systemId = sys;
   XrSession session = XR_NULL_HANDLE;
   CHECK(Fn<PFN_xrCreateSession>("xrCreateSession")(g_inst, &sci, &session));

   auto pollEvent = Fn<PFN_xrPollEvent>("xrPollEvent");
   auto beginSession = Fn<PFN_xrBeginSession>("xrBeginSession");
   XrSessionState state = XR_SESSION_STATE_UNKNOWN;
   auto poll = [&]() {
      XrEventDataBuffer ev { XR_TYPE_EVENT_DATA_BUFFER };
      while (pollEvent(g_inst, &ev) == XR_SUCCESS)
      {
         if (ev.type == XR_TYPE_EVENT_DATA_SESSION_STATE_CHANGED)
         {
            state = reinterpret_cast<XrEventDataSessionStateChanged*>(&ev)->state;
            if (state == XR_SESSION_STATE_READY)
            {
               XrSessionBeginInfo bi { XR_TYPE_SESSION_BEGIN_INFO };
               bi.primaryViewConfigurationType = XR_VIEW_CONFIGURATION_TYPE_PRIMARY_STEREO;
               beginSession(session, &bi);
            }
         }
         ev = { XR_TYPE_EVENT_DATA_BUFFER };
      }
   };
   poll();
   printf("[ok] session started (state %d)\n", (int)state);

   XrReferenceSpaceCreateInfo rsci { XR_TYPE_REFERENCE_SPACE_CREATE_INFO };
   rsci.referenceSpaceType = XR_REFERENCE_SPACE_TYPE_STAGE;
   rsci.poseInReferenceSpace = { { 0, 0, 0, 1 }, { 0, 0, 0 } };
   XrSpace stage = XR_NULL_HANDLE;
   CHECK(Fn<PFN_xrCreateReferenceSpace>("xrCreateReferenceSpace")(session, &rsci, &stage));

   auto createSwapchain = Fn<PFN_xrCreateSwapchain>("xrCreateSwapchain");
   auto enumImages = Fn<PFN_xrEnumerateSwapchainImages>("xrEnumerateSwapchainImages");
   XrSwapchain sc[2] {};
   std::vector<XrSwapchainImageD3D11KHR> imgs[2];
   const int64_t fmts[2] = { DXGI_FORMAT_R8G8B8A8_UNORM_SRGB, DXGI_FORMAT_D32_FLOAT };
   for (int i = 0; i < 2; i++)
   {
      XrSwapchainCreateInfo ci { XR_TYPE_SWAPCHAIN_CREATE_INFO };
      ci.arraySize = 2;
      ci.format = fmts[i];
      ci.width = W;
      ci.height = H;
      ci.mipCount = 1;
      ci.faceCount = 1;
      ci.sampleCount = 1;
      ci.usageFlags = XR_SWAPCHAIN_USAGE_SAMPLED_BIT
         | (i == 0 ? (XR_SWAPCHAIN_USAGE_COLOR_ATTACHMENT_BIT | XR_SWAPCHAIN_USAGE_TRANSFER_SRC_BIT) : (XR_SWAPCHAIN_USAGE_DEPTH_STENCIL_ATTACHMENT_BIT | XR_SWAPCHAIN_USAGE_TRANSFER_DST_BIT));
      CHECK(createSwapchain(session, &ci, &sc[i]));
      uint32_t n = 0;
      CHECK(enumImages(sc[i], 0, &n, nullptr));
      imgs[i].resize(n, { XR_TYPE_SWAPCHAIN_IMAGE_D3D11_KHR });
      CHECK(enumImages(sc[i], n, &n, reinterpret_cast<XrSwapchainImageBaseHeader*>(imgs[i].data())));
   }
   printf("[ok] swapchains (color + depth, texture array)\n");

   auto waitFrame = Fn<PFN_xrWaitFrame>("xrWaitFrame");
   auto beginFrame = Fn<PFN_xrBeginFrame>("xrBeginFrame");
   auto endFrame = Fn<PFN_xrEndFrame>("xrEndFrame");
   auto locateViews = Fn<PFN_xrLocateViews>("xrLocateViews");
   auto acquire = Fn<PFN_xrAcquireSwapchainImage>("xrAcquireSwapchainImage");
   auto waitImg = Fn<PFN_xrWaitSwapchainImage>("xrWaitSwapchainImage");
   auto release = Fn<PFN_xrReleaseSwapchainImage>("xrReleaseSwapchainImage");

   const ULONGLONG start = GetTickCount64();
   int frames = 0;
   // Video: the file is complete when it has stopped growing (the runtime finalizes it inside xrEndFrame)
   uintmax_t lastSize = 0;
   ULONGLONG lastChange = start;
   bool videoDone = false;
   auto keepGoing = [&]() {
      const ULONGLONG now = GetTickCount64();
      if (!video)
         return now - start < 8000 && !fs::exists(png);
      std::error_code e;
      const uintmax_t size = fs::exists(png, e) ? fs::file_size(png, e) : 0;
      if (size != lastSize)
      {
         lastSize = size;
         lastChange = now;
      }
      if (size > 0 && now - start > 8000 && now - lastChange > 2000)
         videoDone = true;
      return now - start < 25000 && !videoDone;
   };
   while (keepGoing())
   {
      poll();
      XrFrameState frameState { XR_TYPE_FRAME_STATE };
      CHECK(waitFrame(session, nullptr, &frameState));
      CHECK(beginFrame(session, nullptr));
      XrViewLocateInfo vli { XR_TYPE_VIEW_LOCATE_INFO };
      vli.viewConfigurationType = XR_VIEW_CONFIGURATION_TYPE_PRIMARY_STEREO;
      vli.displayTime = frameState.predictedDisplayTime;
      vli.space = stage;
      XrViewState vs { XR_TYPE_VIEW_STATE };
      XrView views[2] = { { XR_TYPE_VIEW }, { XR_TYPE_VIEW } };
      uint32_t vc = 0;
      CHECK(locateViews(session, &vli, &vs, 2, &vc, views));
      uint32_t ci = 0, di = 0;
      CHECK(acquire(sc[0], nullptr, &ci));
      CHECK(acquire(sc[1], nullptr, &di));
      XrSwapchainImageWaitInfo wi { XR_TYPE_SWAPCHAIN_IMAGE_WAIT_INFO };
      wi.timeout = XR_INFINITE_DURATION;
      CHECK(waitImg(sc[0], &wi));
      CHECK(waitImg(sc[1], &wi));
      for (UINT eye = 0; eye < 2; eye++)
      {
         D3D11_RENDER_TARGET_VIEW_DESC rd {};
         rd.Format = DXGI_FORMAT_R8G8B8A8_UNORM_SRGB;
         rd.ViewDimension = D3D11_RTV_DIMENSION_TEXTURE2DARRAY;
         rd.Texture2DArray.FirstArraySlice = eye;
         rd.Texture2DArray.ArraySize = 1;
         ID3D11RenderTargetView* rtv = nullptr;
         if (SUCCEEDED(dev->CreateRenderTargetView(imgs[0][ci].texture, &rd, &rtv)))
         {
            const float color[4] = { eye == 0 ? 1.f : 0.f, eye == 0 ? 0.35f : 0.f, eye == 0 ? 0.f : 1.f, 1.f }; // left eye orange
            ctx->ClearRenderTargetView(rtv, color);
            rtv->Release();
         }
         else
         {
            printf("ERROR: RenderTargetView on swapchain image failed\n");
            return 1;
         }
      }
      CHECK(release(sc[0], nullptr));
      CHECK(release(sc[1], nullptr));
      XrCompositionLayerProjectionView pv[2] = { { XR_TYPE_COMPOSITION_LAYER_PROJECTION_VIEW }, { XR_TYPE_COMPOSITION_LAYER_PROJECTION_VIEW } };
      for (int i = 0; i < 2; i++)
      {
         pv[i].pose = views[i].pose;
         pv[i].fov = views[i].fov;
         pv[i].subImage.swapchain = sc[0];
         pv[i].subImage.imageRect = { { 0, 0 }, { (int32_t)W, (int32_t)H } };
         pv[i].subImage.imageArrayIndex = i;
      }
      XrCompositionLayerProjection layer { XR_TYPE_COMPOSITION_LAYER_PROJECTION };
      layer.space = stage;
      layer.viewCount = 2;
      layer.views = pv;
      const XrCompositionLayerBaseHeader* layers[] = { reinterpret_cast<XrCompositionLayerBaseHeader*>(&layer) };
      XrFrameEndInfo fei { XR_TYPE_FRAME_END_INFO };
      fei.displayTime = frameState.predictedDisplayTime;
      fei.environmentBlendMode = XR_ENVIRONMENT_BLEND_MODE_OPAQUE;
      fei.layerCount = 1;
      fei.layers = layers;
      CHECK(endFrame(session, &fei));
      frames++;
   }
   printf("[ok] %d frames rendered\n", frames);
   if (video)
   {
      if (videoDone)
      {
         printf("\nSUCCESS: %ls was written (%llu bytes, orange, 5 s).\n", png.c_str(), (unsigned long long)lastSize);
         return 0;
      }
      printf("\nERROR: no complete video written. See vpxcapture.log next to the DLL.\n");
      return 1;
   }
   if (fs::exists(png))
   {
      printf("\nSUCCESS: %ls was written (should be completely orange).\n", png.c_str());
      return 0;
   }
   printf("\nERROR: no PNG written. See vpxcapture.log next to the DLL.\n");
   return 1;
}

int wmain(int argc, wchar_t** argv)
{
   const int result = RunTest(argc, argv);
   if (!g_noPause)
   {
      printf("\nPress Enter to close...");
      (void)getchar();
   }
   return result;
}
