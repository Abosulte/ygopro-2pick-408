#ifndef RULES408_H
#define RULES408_H

#include <cstdint>
#include <cstring>

// YRP2 keeps all eight words for the RNG. This public checksum identifies
// the encoding, not the sender. Never use it to authorize a recovery.
namespace rules408 {
constexpr uint8_t first_draw = 1, disable_zones = 2;
enum class Status { ordinary, supported, unsupported };
struct Rules {
	Status status = Status::ordinary;
	uint8_t flags = 0;
};

inline uint32_t rotate(uint32_t x, unsigned n) {
	return (x >> n) | (x << (32 - n));
}

// SHA-256 for exactly one fixed-size message, truncated to ten digest bytes.
// Single block only, so neither the DLL nor the server needs a crypto runtime.
inline void checksum(const uint8_t* body, uint8_t* tag) {
	constexpr char prefix[] = "Abosulte/ygopro-408/room-rules";
	constexpr unsigned n = sizeof(prefix) - 1 + 22;
	static_assert(n <= 55, "room rules must fit in one SHA-256 block");
	uint8_t block[64]{};
	std::memcpy(block, prefix, sizeof(prefix) - 1);
	std::memcpy(block + sizeof(prefix) - 1, body, 22);
	block[n] = 0x80;
	block[62] = uint8_t((n * 8) >> 8);
	block[63] = uint8_t(n * 8);
	static constexpr uint32_t k[] = {
		0x428a2f98,0x71374491,0xb5c0fbcf,0xe9b5dba5,0x3956c25b,0x59f111f1,0x923f82a4,0xab1c5ed5,
		0xd807aa98,0x12835b01,0x243185be,0x550c7dc3,0x72be5d74,0x80deb1fe,0x9bdc06a7,0xc19bf174,
		0xe49b69c1,0xefbe4786,0x0fc19dc6,0x240ca1cc,0x2de92c6f,0x4a7484aa,0x5cb0a9dc,0x76f988da,
		0x983e5152,0xa831c66d,0xb00327c8,0xbf597fc7,0xc6e00bf3,0xd5a79147,0x06ca6351,0x14292967,
		0x27b70a85,0x2e1b2138,0x4d2c6dfc,0x53380d13,0x650a7354,0x766a0abb,0x81c2c92e,0x92722c85,
		0xa2bfe8a1,0xa81a664b,0xc24b8b70,0xc76c51a3,0xd192e819,0xd6990624,0xf40e3585,0x106aa070,
		0x19a4c116,0x1e376c08,0x2748774c,0x34b0bcb5,0x391c0cb3,0x4ed8aa4a,0x5b9cca4f,0x682e6ff3,
		0x748f82ee,0x78a5636f,0x84c87814,0x8cc70208,0x90befffa,0xa4506ceb,0xbef9a3f7,0xc67178f2
	};
	uint32_t w[64]{};
	for(unsigned i = 0; i < 64; ++i)
		w[i / 4] = (w[i / 4] << 8) | block[i];
	for(unsigned i = 16; i < 64; ++i) {
		const auto x = w[i - 15], y = w[i - 2];
		w[i] = w[i - 16] + (rotate(x,7) ^ rotate(x,18) ^ (x >> 3)) +
		       w[i - 7] + (rotate(y,17) ^ rotate(y,19) ^ (y >> 10));
	}
	uint32_t a = 0x6a09e667, b = 0xbb67ae85, c = 0x3c6ef372, d = 0xa54ff53a;
	uint32_t e = 0x510e527f, f = 0x9b05688c, g = 0x1f83d9ab, h = 0x5be0cd19;
	for(unsigned i = 0; i < 64; ++i) {
		const auto t1 = h + (rotate(e,6) ^ rotate(e,11) ^ rotate(e,25)) +
		                ((e & f) ^ (~e & g)) + k[i] + w[i];
		const auto t2 = (rotate(a,2) ^ rotate(a,13) ^ rotate(a,22)) +
		                ((a & b) ^ (a & c) ^ (b & c));
		h = g; g = f; f = e; e = d + t1;
		d = c; c = b; b = a; a = t1 + t2;
	}
	const uint32_t hash[] = {a + 0x6a09e667u, b + 0xbb67ae85u, c + 0x3c6ef372u};
	for(unsigned i = 0; i < 10; ++i)
		tag[i] = uint8_t(hash[i / 4] >> (24 - (i % 4) * 8));
}

inline void unpack(const uint32_t* words, uint8_t* bytes) {
	for(unsigned i = 0; i < 32; ++i)
		bytes[i] = uint8_t(words[i / 4] >> (8 * (i % 4)));
}
inline void pack(const uint8_t* bytes, uint32_t* words) {
	for(unsigned i = 0; i < 8; ++i, bytes += 4)
		words[i] = bytes[0] | (uint32_t(bytes[1]) << 8) |
		           (uint32_t(bytes[2]) << 16) | (uint32_t(bytes[3]) << 24);
}

inline Rules decode(const uint32_t* words) {
	uint8_t bytes[32], tag[10];
	unpack(words, bytes);
	checksum(bytes, tag);
	if(std::memcmp(bytes + 22, tag, sizeof tag))
		return {};
	if(bytes[20] != 1 || (bytes[21] & ~(first_draw | disable_zones)))
		return {Status::unsupported, 0};
	return {Status::supported, bytes[21]};
}

inline bool encode_v1(const uint8_t* entropy, uint8_t flags, uint32_t* words) {
	uint8_t bytes[32];
	std::memcpy(bytes, entropy, 20);
	bytes[20] = 1;
	bytes[21] = flags;
	checksum(bytes, bytes + 22);
	pack(bytes, words);
	const auto result = decode(words);
	return result.status == Status::supported && result.flags == flags;
}
} // namespace rules408
#endif
