#pragma once

#include <cstdint>
#include <string>
#include <vector>

namespace black_hydra::video {

struct I420Frame {
  uint32_t width = 0;
  uint32_t height = 0;
  uint32_t y_stride = 0;
  uint32_t chroma_stride = 0;
  std::vector<uint8_t> y;
  std::vector<uint8_t> u;
  std::vector<uint8_t> v;
};

// Convert a CPU-mapped 4-byte-per-pixel PipeWire frame to I420.
// red_first=true means RGBA/RGBx; false means BGRA/BGRx.
bool Convert32BitToI420(const uint8_t* src, uint32_t width,
                         uint32_t height, uint32_t stride,
                         bool red_first, I420Frame* output,
                         std::string* error);

}  // namespace black_hydra::video
