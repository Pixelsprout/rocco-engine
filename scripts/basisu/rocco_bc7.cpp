/*
The one translation unit of the bc7 archive: the bc7f encoder of
basis_universal. build-basisu for each OS compiles it.

The anonymous namespace gives the whole library internal linkage, so the
compiler drops all that bc7f does not use. The host links no C++ runtime, and
this file must not make it need one. The standard headers come first, because
their include guards keep them out of the namespace.
*/
#define BASISD_SUPPORT_KTX2_ZSTD 0

#include <algorithm>
#include <assert.h>
#include <atomic>
#include <cfloat>
#include <chrono>
#include <cmath>
#include <condition_variable>
#include <cstdint>
#include <cstring>
#include <exception>
#include <fenv.h>
#include <functional>
#include <initializer_list>
#include <inttypes.h>
#include <iterator>
#include <limits.h>
#include <limits>
#include <math.h>
#include <memory.h>
#include <mutex>
#include <random>
#include <stdarg.h>
#include <stdint.h>
#include <stdio.h>
#include <stdlib.h>
#include <string.h>
#include <string>
#include <thread>
#include <type_traits>
#include <utility>
#include <vector>
#if defined(_MSC_VER)
#include <intrin.h>
#include <malloc.h>
#endif
#if defined(__aarch64__)
#include <arm_neon.h>
#else
#include <smmintrin.h>
#endif

#if defined(_MSC_VER) && !defined(__clang__)
/* Unused ASTC tables have constructors and destructors. This puts them in a
section that nothing runs, and replaces atexit, which ucrtbase.dll lacks. */
static int __cdecl rocco_bc7_no_exit(void(__cdecl *)(void)) { return 0; }
#pragma section(".bc7$x", read)
#pragma init_seg(".bc7$x", rocco_bc7_no_exit)
/* Their destructors name this, and the host links no C++ runtime. */
void __cdecl operator delete(void *memory, size_t) noexcept { free(memory); }
#endif

namespace {
/* The library adds overloads to std::swap, which must stay in this namespace. */
namespace std {
using namespace ::std;
using ::std::swap;
#if defined(_MSC_VER) && !defined(__clang__)
/* cl calls the C sqrtf for a negative number, and the host does not import it. */
inline float sqrtf(float v) { return _mm_cvtss_f32(_mm_sqrt_ss(_mm_set_ss(v))); }
#endif
}
#if defined(_MSC_VER) && !defined(__clang__)
using std::sqrtf;
#endif
#include "../../basis_universal/transcoder/basisu_transcoder.cpp"

namespace basist {
namespace bc7f {
/* basisu_transcoder_init without the tables that bc7f does not read. Those
allocate and can abort. */
void rocco_init() {
	/* The tables of a block with one colour. */
	uastc_init();
#if BASISD_TRANSCODER_SIMD
	/* Odin's default x64 target already needs SSE4.1 and POPCNT. */
	g_transcoder_use_simd = true;
	g_transcoder_has_popcnt = true;
#endif
	const auto fill = [](vec4F *table, const uint32_t *weights, uint32_t count) {
		for (uint32_t i = 0; i < count; i++) {
			const float w = (float)weights[i] * (1.0f / 64.0f);
			table[i].set(w * w, (1.0f - w) * w, (1.0f - w) * (1.0f - w), w);
		}
	};
	fill(g_bc7_2bit_ls_tab, g_bc7_weights2, 4);
	fill(g_bc7_3bit_ls_tab, g_bc7_weights3, 8);
	fill(g_bc7_4bit_ls_tab, g_bc7_weights4, 16);
	for (uint32_t i = 0; i < 64; i++) {
		uint32_t two = 0, three = 0;
		for (uint32_t j = 0; j < 16; j++) {
			two |= (uint32_t)g_bc7_partition2[i * 16 + j] << j;
			const uint32_t subset = g_bc7_partition3[i * 16 + j];
			if (subset < 2) {
				three |= (subset ? 0x10000u : 1u) << j;
			}
		}
		g_bc7_part2_bitmasks[i] = (uint16_t)two;
		g_part3_bitmasks[i] = three;
	}
	init_fast_pbit_luts();
}
}
}
}

/* Fills the encoder's tables. Call it once, before any encode. */
extern "C" void rocco_bc7_init(void) {
	basist::bc7f::rocco_init();
}

/* Encodes one RGBA8 image into 16 bytes for each block of 4 x 4 texels, in
rows. A block that reaches past an edge repeats the last texel. */
extern "C" void rocco_bc7_encode(uint8_t *blocks, const uint8_t *rgba, int32_t width, int32_t height) {
	const uint32_t flags = basist::bc7f::cPackBC7FlagDefault | basist::bc7f::cPackBC7FlagExactOpaqueAlpha;
	for (int32_t y = 0; y < height; y += 4) {
		for (int32_t x = 0; x < width; x += 4) {
			basist::color_rgba texels[16];
			for (int32_t j = 0; j < 4; j++) {
				const uint8_t *row = rgba + (size_t)(y + j < height ? y + j : height - 1) * width * 4;
				for (int32_t i = 0; i < 4; i++) {
					memcpy(&texels[j * 4 + i], row + (size_t)(x + i < width ? x + i : width - 1) * 4, 4);
				}
			}
			basist::bc7f::fast_pack_bc7_auto_rgba(blocks, texels, flags);
			blocks += 16;
		}
	}
}

/* Decodes one block into 16 RGBA8 texels. Only the engine tests call it. */
extern "C" void rocco_bc7_decode_block(uint8_t *rgba, const uint8_t *block) {
	basist::bc7u::unpack_bc7(block, reinterpret_cast<basist::color_rgba *>(rgba));
}
