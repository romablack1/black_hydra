#include "kwin_frame_converter.h"

#include <limits>

namespace black_hydra::video {
namespace {

uint8_t ClipByte(int value) {
  if (value < 0) return 0;
  if (value > 255) return 255;
  return static_cast<uint8_t>(value);
}

}  // namespace

bool Convert32BitToI420(const uint8_t* src, uint32_t width,
                         uint32_t height, uint32_t stride,
                         bool red_first, I420Frame* output,
                         std::string* error) {
  if (output == nullptr || src == nullptr || width == 0 || height == 0) {
    if (error) *error = "Frame converter received a null or empty input";
    return false;
  }
  const uint64_t row_bytes = static_cast<uint64_t>(width) * 4U;
  const uint64_t required_bytes = height == 0
      ? 0
      : static_cast<uint64_t>(stride) * (height - 1U) + row_bytes;
  if (width > 7680U || height > 4320U ||
      static_cast<uint64_t>(width) * height > 16ULL * 1024ULL * 1024ULL ||
      stride < row_bytes || required_bytes > 256ULL * 1024ULL * 1024ULL) {
    if (error) *error = "Frame dimensions or row stride exceed the safe limits";
    return false;
  }

  const uint32_t chroma_width = (width + 1U) / 2U;
  const uint32_t chroma_height = (height + 1U) / 2U;
  const uint64_t y_size = static_cast<uint64_t>(width) * height;
  const uint64_t chroma_size = static_cast<uint64_t>(chroma_width) * chroma_height;
  if (y_size + 2U * chroma_size >
      static_cast<uint64_t>(std::numeric_limits<int>::max())) {
    if (error) *error = "Frame is too large for the libwebrtc I420 API";
    return false;
  }

  I420Frame frame;
  frame.width = width;
  frame.height = height;
  frame.y_stride = width;
  frame.chroma_stride = chroma_width;
  frame.y.resize(static_cast<size_t>(y_size));
  frame.u.resize(static_cast<size_t>(chroma_size));
  frame.v.resize(static_cast<size_t>(chroma_size));

  const auto channel = [red_first](const uint8_t* pixel, int index) -> int {
    if (red_first) {
      if (index == 0) return pixel[0];
      if (index == 1) return pixel[1];
      return pixel[2];
    }
    if (index == 0) return pixel[2];
    if (index == 1) return pixel[1];
    return pixel[0];
  };

  for (uint32_t row = 0; row < height; ++row) {
    const uint8_t* source_line = src + static_cast<size_t>(row) * stride;
    uint8_t* y_line = frame.y.data() + static_cast<size_t>(row) * width;
    for (uint32_t col = 0; col < width; ++col) {
      const uint8_t* pixel = source_line + static_cast<size_t>(col) * 4U;
      const int red = channel(pixel, 0);
      const int green = channel(pixel, 1);
      const int blue = channel(pixel, 2);
      y_line[col] = ClipByte(((66 * red + 129 * green + 25 * blue + 128) >> 8) + 16);
    }
  }

  for (uint32_t row = 0; row < height; row += 2U) {
    for (uint32_t col = 0; col < width; col += 2U) {
      int red_sum = 0;
      int green_sum = 0;
      int blue_sum = 0;
      int samples = 0;
      for (uint32_t dy = 0; dy < 2U && row + dy < height; ++dy) {
        const uint8_t* source_line = src + static_cast<size_t>(row + dy) * stride;
        for (uint32_t dx = 0; dx < 2U && col + dx < width; ++dx) {
          const uint8_t* pixel = source_line + static_cast<size_t>(col + dx) * 4U;
          red_sum += channel(pixel, 0);
          green_sum += channel(pixel, 1);
          blue_sum += channel(pixel, 2);
          ++samples;
        }
      }
      const int red = red_sum / samples;
      const int green = green_sum / samples;
      const int blue = blue_sum / samples;
      const size_t index = static_cast<size_t>(row / 2U) * chroma_width + col / 2U;
      frame.u[index] = ClipByte(((-38 * red - 74 * green + 112 * blue + 128) >> 8) + 128);
      frame.v[index] = ClipByte(((112 * red - 94 * green - 18 * blue + 128) >> 8) + 128);
    }
  }

  *output = std::move(frame);
  if (error) error->clear();
  return true;
}

}  // namespace black_hydra::video
