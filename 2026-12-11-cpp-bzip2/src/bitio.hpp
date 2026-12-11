// Bit-level I/O and the bzip2 CRC.  bzip2 writes every field MSB-first and
// uses the *non-reflected* CRC-32 (polynomial 0x04C11DB7, as in POSIX cksum
// but without the length suffix).
#pragma once
#include <cstdint>
#include <cstddef>
#include <stdexcept>
#include <string>
#include <vector>

namespace birch {

struct Crc32 {
    uint32_t table[256];
    Crc32() {
        for (uint32_t i = 0; i < 256; i++) {
            uint32_t c = i << 24;
            for (int k = 0; k < 8; k++) c = (c & 0x80000000u) ? (c << 1) ^ 0x04C11DB7u : (c << 1);
            table[i] = c;
        }
    }
    static const Crc32& get() { static Crc32 t; return t; }
};
inline uint32_t crcUpdate(uint32_t crc, uint8_t b) {
    return (crc << 8) ^ Crc32::get().table[(crc >> 24) ^ b];
}

struct DataError : std::runtime_error {
    explicit DataError(const std::string& m) : std::runtime_error(m) {}
};

class BitWriter {
public:
    std::vector<uint8_t> out;
    void put(int n, uint32_t v) {          // 0 <= n <= 32
        if (n == 0) return;
        acc_ = (acc_ << n) | (uint64_t(v) & ((uint64_t(1) << n) - 1));
        nacc_ += n;
        while (nacc_ >= 8) { nacc_ -= 8; out.push_back(uint8_t(acc_ >> nacc_)); }
    }
    void putByte(uint8_t b) { put(8, b); }
    void put48(uint64_t v) { put(24, uint32_t(v >> 24)); put(24, uint32_t(v & 0xFFFFFF)); }
    // Append another writer's bits (used to stitch independently encoded blocks).
    void append(const BitWriter& o) {
        if (nacc_ == 0) out.insert(out.end(), o.out.begin(), o.out.end());
        else for (uint8_t b : o.out) put(8, b);
        put(o.nacc_, uint32_t(o.acc_ & ((uint64_t(1) << o.nacc_) - 1)));
    }
    void padToByte() { if (nacc_) put(8 - nacc_, 0); }
    uint64_t bitCount() const { return uint64_t(out.size()) * 8 + nacc_; }
private:
    uint64_t acc_ = 0;
    int nacc_ = 0;
};

// Reader over an in-memory buffer.  Reading past the end yields zero bits and
// sets a flag; callers turn that into "unexpected end of file".
class BitReader {
public:
    BitReader(const uint8_t* p, size_t n, uint64_t bitpos = 0) : p_(p), n_(n) { seek(bitpos); }
    void seek(uint64_t bitpos) {
        pos_ = size_t(bitpos >> 3); acc_ = 0; nacc_ = 0; refill();
        int skip = int(bitpos & 7);
        if (skip) { acc_ <<= skip; nacc_ -= skip; }
    }
    uint32_t get(int k) {                  // 1 <= k <= 32
        if (nacc_ < k) refill();
        uint32_t v = uint32_t(acc_ >> (64 - k));
        acc_ <<= k; nacc_ -= k;
        return v;
    }
    uint32_t bit() { return get(1); }
    uint32_t peek(int k) { if (nacc_ < k) refill(); return uint32_t(acc_ >> (64 - k)); }
    void skip(int k) { acc_ <<= k; nacc_ -= k; }
    uint64_t get48() { uint64_t hi = get(24); return (hi << 24) | get(24); }
    uint64_t tell() const { return uint64_t(pos_) * 8 - nacc_; }
    bool overrun() const { return tell() > uint64_t(n_) * 8; }
    size_t size() const { return n_; }
private:
    void refill() {
        while (nacc_ <= 56) {
            uint64_t b = pos_ < n_ ? p_[pos_] : 0;
            pos_++;
            acc_ |= b << (56 - nacc_);
            nacc_ += 8;
        }
    }
    const uint8_t* p_;
    size_t n_, pos_ = 0;
    uint64_t acc_ = 0;
    int nacc_ = 0;
};

constexpr uint64_t BLOCK_MAGIC = 0x314159265359ull;  // BCD pi
constexpr uint64_t EOS_MAGIC   = 0x177245385090ull;  // BCD sqrt(pi)

} // namespace birch
