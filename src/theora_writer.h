// Minimal Ogg Theora (.ogv) writer: top-down BGRA frames in, constant frame rate.
// Uses libtheora + libogg (BSD licence, linked statically). Portable C++ (no Windows dependencies).
#pragma once
#include <theora/theoraenc.h>
#include <ogg/ogg.h>
#include <cstdio>
#include <cstdint>
#include <cstring>
#include <string>
#include <vector>

class TheoraWriter
{
public:
   ~TheoraWriter() { Close(); }

   // quality 0..63 (higher = better). bitrate in bit/s (0 = quality mode). speedLevel: 0 = best .. max = fastest, -1 = encoder default
   bool Open(FILE* file, unsigned w, unsigned h, int fps, int quality, long bitrate, int speedLevel)
   {
      m_file = file;
      m_w = w;
      m_h = h;
      th_info info;
      th_info_init(&info);
      info.frame_width = (w + 15) & ~15u;
      info.frame_height = (h + 15) & ~15u;
      info.pic_width = w;
      info.pic_height = h;
      info.pic_x = 0;
      info.pic_y = 0;
      info.fps_numerator = (ogg_uint32_t)fps;
      info.fps_denominator = 1;
      info.aspect_numerator = 1;
      info.aspect_denominator = 1;
      info.colorspace = TH_CS_UNSPECIFIED;
      info.pixel_fmt = TH_PF_420;
      info.target_bitrate = (int)bitrate;
      info.quality = bitrate > 0 ? 0 : quality;
      info.keyframe_granule_shift = 6; // keyframe at least every 64 frames
      m_enc = th_encode_alloc(&info);
      th_info_clear(&info);
      if (m_enc == nullptr)
         return false;
      // Speed level: 0 = best quality (slowest) .. max. The highest level costs a lot of quality (~6 dB PSNR).
      int maxSpeed = 0;
      if (speedLevel >= 0 && th_encode_ctl(m_enc, TH_ENCCTL_GET_SPLEVEL_MAX, &maxSpeed, sizeof(maxSpeed)) == 0)
      {
         int sp = speedLevel < maxSpeed ? speedLevel : maxSpeed;
         th_encode_ctl(m_enc, TH_ENCCTL_SET_SPLEVEL, &sp, sizeof(sp));
      }
      ogg_stream_init(&m_os, 0x56505843); // serial "VPXC"
      m_osInit = true;

      th_comment tc;
      th_comment_init(&tc);
      th_comment_add_tag(&tc, (char*)"ENCODER", (char*)"VPX VR Capture");
      ogg_packet op;
      bool first = true;
      int r;
      while ((r = th_encode_flushheader(m_enc, &tc, &op)) > 0)
      {
         ogg_stream_packetin(&m_os, &op);
         if (first)
         {
            // The first header packet must be alone on the first page
            FlushPages(true);
            first = false;
         }
      }
      th_comment_clear(&tc);
      if (r < 0)
         return false;
      FlushPages(true);

      m_cw = info.frame_width; // not valid after clear: recompute
      m_fw = (w + 15) & ~15u;
      m_fh = (h + 15) & ~15u;
      m_y.assign((size_t)m_fw * m_fh, 0);
      m_cb.assign((size_t)(m_fw / 2) * (m_fh / 2), 128);
      m_cr.assign((size_t)(m_fw / 2) * (m_fh / 2), 128);
      return true;
   }

   // Writes one frame. 'last' must be true for the final frame (marks the end of the stream).
   bool WriteFrame(const uint8_t* bgra, bool last)
   {
      if (m_enc == nullptr)
         return false;
      // BGRA -> Y'CbCr 4:2:0 (BT.601 limited range, what Theora players expect)
      for (unsigned y = 0; y < m_h; y++)
      {
         const uint8_t* src = bgra + (size_t)y * m_w * 4;
         uint8_t* dy = m_y.data() + (size_t)y * m_fw;
         for (unsigned x = 0; x < m_w; x++, src += 4)
            dy[x] = (uint8_t)((66 * src[2] + 129 * src[1] + 25 * src[0] + 128 + 4096) >> 8);
      }
      const unsigned cw = m_fw / 2;
      for (unsigned y = 0; y + 1 < m_h; y += 2)
      {
         const uint8_t* r0 = bgra + (size_t)y * m_w * 4;
         const uint8_t* r1 = r0 + (size_t)m_w * 4;
         uint8_t* dcb = m_cb.data() + (size_t)(y / 2) * cw;
         uint8_t* dcr = m_cr.data() + (size_t)(y / 2) * cw;
         for (unsigned x = 0; x + 1 < m_w; x += 2)
         {
            const int b = r0[x * 4] + r0[x * 4 + 4] + r1[x * 4] + r1[x * 4 + 4];
            const int g = r0[x * 4 + 1] + r0[x * 4 + 5] + r1[x * 4 + 1] + r1[x * 4 + 5];
            const int r = r0[x * 4 + 2] + r0[x * 4 + 6] + r1[x * 4 + 2] + r1[x * 4 + 6];
            // averages of 4 pixels: divide by 4 (>> 2) folded into the shift
            dcb[x / 2] = (uint8_t)((-38 * r - 74 * g + 112 * b + 512 + 4 * 32768) >> 10);
            dcr[x / 2] = (uint8_t)((112 * r - 94 * g - 18 * b + 512 + 4 * 32768) >> 10);
         }
      }
      th_ycbcr_buffer buf;
      buf[0].width = m_fw; buf[0].height = m_fh; buf[0].stride = (int)m_fw; buf[0].data = m_y.data();
      buf[1].width = cw; buf[1].height = m_fh / 2; buf[1].stride = (int)cw; buf[1].data = m_cb.data();
      buf[2].width = cw; buf[2].height = m_fh / 2; buf[2].stride = (int)cw; buf[2].data = m_cr.data();
      if (th_encode_ycbcr_in(m_enc, buf) != 0)
         return false;
      ogg_packet op;
      int r;
      while ((r = th_encode_packetout(m_enc, last ? 1 : 0, &op)) > 0)
         ogg_stream_packetin(&m_os, &op);
      if (r < 0)
         return false;
      FlushPages(last);
      return !ferror(m_file);
   }

   void Close()
   {
      if (m_osInit)
      {
         FlushPages(true);
         ogg_stream_clear(&m_os);
         m_osInit = false;
      }
      if (m_enc)
      {
         th_encode_free(m_enc);
         m_enc = nullptr;
      }
   }

private:
   void FlushPages(bool force)
   {
      ogg_page og;
      while (force ? ogg_stream_flush(&m_os, &og) : ogg_stream_pageout(&m_os, &og))
      {
         fwrite(og.header, 1, (size_t)og.header_len, m_file);
         fwrite(og.body, 1, (size_t)og.body_len, m_file);
      }
   }

   FILE* m_file = nullptr;
   th_enc_ctx* m_enc = nullptr;
   ogg_stream_state m_os {};
   bool m_osInit = false;
   unsigned m_w = 0, m_h = 0, m_fw = 0, m_fh = 0, m_cw = 0;
   std::vector<uint8_t> m_y, m_cb, m_cr;
};
