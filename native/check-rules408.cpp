// C++14, run against the exact mtrandom.h used by each build, including MSVC.
#include <cstddef>
#include <cstdio>
#include <cstring>
#include "mtrandom.h"
#include "rules408.h"

#define CHECK(test) do { if(!(test)) { std::fprintf(stderr, "408 check failed: %s\n", #test); return 1; } } while(0)

int main() {
	using namespace rules408;
	const char* tags[] = {
		"a7420aa824e97442fae0", "fb46ec84f59971afc963",
		"3c981232937122ac64d6", "bfb4f508d9dfc726b8ce"
	};
	uint8_t entropy[20], bytes[32];
	for(unsigned i = 0; i < sizeof entropy; ++i)
		entropy[i] = uint8_t(i);
	uint32_t words[9]{};
	CHECK(decode(words).status == Status::ordinary);
	for(uint8_t f = 0; f < 4; ++f) {
		CHECK(encode_v1(entropy, f, words));
		unpack(words, bytes);
		CHECK(!std::memcmp(entropy, bytes, 20) && bytes[20] == 1 && bytes[21] == f);
		const char hex[] = "0123456789abcdef";
		for(unsigned i = 0; i < 10; ++i) {
			CHECK(hex[bytes[22+i] >> 4] == tags[f][2*i]);
			CHECK(hex[bytes[22+i] & 15] == tags[f][2*i+1]);
		}
		const auto rules = decode(words);
		CHECK(rules.status == Status::supported && rules.flags == f);
	}
	CHECK(words[0] == 0x03020100 && words[5] == 0xb4bf0301 &&
	      words[6] == 0xdfd908f5 && words[7] == 0xceb826c7);
	words[8] = 1;
	mtrandom core(words, 8), shuffle(words, 9);
	for(uint32_t value : {0x81a9ebfcu, 0x8271da4au, 0xabdb25aeu, 0x2bd1f2c0u, 0x6d4cc924u})
		CHECK(core.rand() == value);
	std::vector<int> deck;
	for(int i = 0; i < 40; ++i) deck.push_back(i);
	shuffle.shuffle_vector(deck);
	const std::vector<int> expected{
		10,27,31,2,36,9,17,19,21,33,11,15,23,22,1,32,37,34,6,20,
		28,26,39,13,29,30,7,38,8,5,35,16,3,12,4,24,14,0,18,25
	};
	CHECK(deck == expected);
	for(unsigned i = 0; i < 256; ++i) {
		words[i / 32] ^= 1u << (i % 32);
		CHECK(decode(words).status == Status::ordinary && !decode(words).flags);
		words[i / 32] ^= 1u << (i % 32);
	}
	bytes[20] = 2;
	checksum(bytes, bytes + 22);
	pack(bytes, words);
	CHECK(decode(words).status == Status::unsupported);
	CHECK(!encode_v1(entropy, 4, words));
	CHECK(decode(words).status == Status::unsupported);
	std::puts("408 v1 tags, endian order, RNG, shuffle and invalid seeds passed");
}
