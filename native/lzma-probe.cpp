// Follow the pinned server's Replay::EndRecord branch, including pre-5.4 liblzma.
#include <cstdio>
#include <cstdlib>
#include <cstring>
#include <lzma.h>

int main() {
    lzma_options_lzma options{};
    if (lzma_lzma_preset(&options, 5)) return 1;
    options.dict_size = 1U << 24;
    options.nice_len = 32;
    options.mf = LZMA_MF_BT4;
#if NEED_EXT || defined(LZMA_FILTER_LZMA1EXT)
    const auto id = LZMA_FILTER_LZMA1EXT;
    options.ext_flags = 0;
#else
    const auto id = LZMA_FILTER_LZMA1;
#endif
    if (!lzma_filter_encoder_is_supported(id) || !lzma_filter_decoder_is_supported(id)) return 1;
    lzma_filter encode[] = {{id, &options}, {LZMA_VLI_UNKNOWN, nullptr}};
    const uint8_t input[] = "YRP2 replay test";
    uint8_t props[5], packed[128], decoded[sizeof input + 1];
    size_t size = 0, src = 0, dst = 0;
    if (lzma_properties_encode(encode, props) != LZMA_OK ||
        lzma_raw_buffer_encode(encode, nullptr, input, sizeof input, packed, &size, sizeof packed) != LZMA_OK)
        return 1;
    lzma_filter decode[] = {{id, nullptr}, {LZMA_VLI_UNKNOWN, nullptr}};
    if (lzma_properties_decode(decode, nullptr, props, sizeof props) != LZMA_OK) return 1;
#if NEED_EXT || defined(LZMA_FILTER_LZMA1EXT)
    auto& opts = *static_cast<lzma_options_lzma*>(decode[0].options);
    lzma_set_ext_size(opts, sizeof input);
    opts.ext_flags = LZMA_LZMA1EXT_ALLOW_EOPM;
#endif
    const auto status = lzma_raw_buffer_decode(decode, nullptr, packed, &src, size, decoded, &dst, sizeof decoded);
    // One options block from the default allocator. XZ 5.2 lacks lzma_filters_free.
    std::free(decode[0].options);
    if (status != LZMA_OK || src != size || dst != sizeof input || std::memcmp(input, decoded, dst)) return 1;
    puts(lzma_version_string());
}
