#include "kwin_frame_converter.h"

#include <cassert>
#include <cstdint>
#include <iostream>
#include <vector>

int main() {
  // 2x2 opaque red pixels in BGRA order.
  const std::vector<uint8_t> red_bgra = {
      0, 0, 255, 255, 0, 0, 255, 255,
      0, 0, 255, 255, 0, 0, 255, 255};
  black_hydra::video::I420Frame frame;
  std::string error;
  assert(black_hydra::video::Convert32BitToI420(
      red_bgra.data(), 2, 2, 8, false, &frame, &error));
  assert(frame.width == 2 && frame.height == 2);
  assert(frame.y.size() == 4 && frame.u.size() == 1 && frame.v.size() == 1);
  assert(frame.y[0] == 82);
  assert(frame.u[0] == 90);
  assert(frame.v[0] == 240);

  // Same red frame in RGBA order and with padded rows.
  const std::vector<uint8_t> red_rgba_padded = {
      255, 0, 0, 255, 255, 0, 0, 255, 0, 0, 0, 0,
      255, 0, 0, 255, 255, 0, 0, 255, 0, 0, 0, 0};
  black_hydra::video::I420Frame padded;
  assert(black_hydra::video::Convert32BitToI420(
      red_rgba_padded.data(), 2, 2, 12, true, &padded, &error));
  assert(padded.y == frame.y && padded.u == frame.u && padded.v == frame.v);

  // Odd dimensions use ceil(width/2) x ceil(height/2) chroma planes.
  const std::vector<uint8_t> odd(3U * 3U * 4U, 0U);
  black_hydra::video::I420Frame odd_frame;
  assert(black_hydra::video::Convert32BitToI420(
      odd.data(), 3, 3, 12, false, &odd_frame, &error));
  assert(odd_frame.y.size() == 9);
  assert(odd_frame.u.size() == 4 && odd_frame.v.size() == 4);

  // Reject invalid stride and empty input instead of emitting blank frames.
  black_hydra::video::I420Frame invalid;
  assert(!black_hydra::video::Convert32BitToI420(
      red_bgra.data(), 2, 2, 4, false, &invalid, &error));
  assert(!error.empty());
  assert(!black_hydra::video::Convert32BitToI420(
      nullptr, 2, 2, 8, false, &invalid, &error));

  std::cout << "KWIN_FRAME_CONVERTER_TESTS_OK\n";
  return 0;
}
