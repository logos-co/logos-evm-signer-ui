#pragma once

// logos-tx-decoder's C API, faked: no decoder, so the backend reads no calldata.
struct LogosTxDecoder;

inline LogosTxDecoder *logos_tx_decoder_new(void) { return nullptr; }
inline void logos_tx_decoder_free(LogosTxDecoder *) {}
inline void logos_tx_decoder_string_free(char *) {}
inline char *logos_tx_decoder_describe_render_lines(LogosTxDecoder *, const char *) { return nullptr; }
