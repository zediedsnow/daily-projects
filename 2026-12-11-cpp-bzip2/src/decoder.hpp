// bzip2 decompressor.
//
// The block decoder takes a bit offset and returns everything about that
// block (output bytes, CRCs, where it ended) without touching shared state.
// That makes parallel decompression possible even though bzip2 blocks are
// not byte aligned and have no index: scan the file for the 48-bit block
// magic at every bit offset, decode the candidates speculatively on worker
// threads, then walk the real chain of blocks in order.  A false candidate
// (the magic appearing inside compressed data) simply never gets used, and a
// real block's result is identical to what the sequential decoder computes,
// so the output and the error messages are the same for any thread count.
#pragma once
#include <atomic>
#include <cstring>
#include <functional>
#include <map>
#include <string>
#include <thread>
#include <vector>
#include "bitio.hpp"
#include "huffman.hpp"

namespace birch {

constexpr int MAX_SELECTORS = 18002;

struct BlockResult {
    bool ok = false;
    std::string err;
    uint64_t endBit = 0;          // bit offset just after the block's data
    std::vector<uint8_t> out;
    uint32_t storedCrc = 0, crc = 0;
    int level = 0;
};

inline BlockResult decodeBlockAt(const uint8_t* data, size_t n, uint64_t bitpos, int level) {
    BlockResult R;
    R.level = level;
    BitReader br(data, n, bitpos);
    try {
        R.storedCrc = br.get(32);
        if (br.bit()) throw DataError("randomised blocks (bzip2 < 0.9.5) are not supported");
        int32_t origPtr = int32_t(br.get(24));
        if (origPtr > 10 + 100000 * level) throw DataError("origPtr out of range");

        bool inUse16[16];
        for (int i = 0; i < 16; i++) inUse16[i] = br.bit();
        uint8_t seqToUnseq[256];
        int nInUse = 0;
        for (int i = 0; i < 16; i++)
            if (inUse16[i]) for (int j = 0; j < 16; j++) if (br.bit()) seqToUnseq[nInUse++] = uint8_t(i * 16 + j);
        if (nInUse == 0) throw DataError("empty symbol map");
        const int alphaSize = nInUse + 2, EOB = nInUse + 1;

        int nGroups = int(br.get(3));
        if (nGroups < 2 || nGroups > 6) throw DataError("bad number of Huffman tables");
        int nSelectors = int(br.get(15));
        if (nSelectors < 1) throw DataError("no selectors");
        std::vector<uint8_t> selMtf(std::min(nSelectors, MAX_SELECTORS));
        for (int i = 0; i < nSelectors; i++) {
            int j = 0;
            while (br.bit()) { j++; if (j >= nGroups) throw DataError("bad selector"); }
            if (i < MAX_SELECTORS) selMtf[i] = uint8_t(j);
            if (br.overrun()) throw DataError("truncated");
        }
        if (nSelectors > MAX_SELECTORS) nSelectors = MAX_SELECTORS;
        std::vector<uint8_t> selector(nSelectors);
        {
            uint8_t pos[6];
            for (int v = 0; v < nGroups; v++) pos[v] = uint8_t(v);
            for (int i = 0; i < nSelectors; i++) {
                int v = selMtf[i];
                uint8_t tmp = pos[v];
                for (; v > 0; v--) pos[v] = pos[v - 1];
                pos[0] = tmp;
                selector[i] = tmp;
            }
        }
        std::vector<DecodeTable> tables(nGroups);
        uint8_t len[MAX_ALPHA];
        for (int t = 0; t < nGroups; t++) {
            int curr = int(br.get(5));
            for (int i = 0; i < alphaSize; i++) {
                for (;;) {
                    if (curr < 1 || curr > 20) throw DataError("bad code length");
                    if (!br.bit()) break;
                    curr += br.bit() ? -1 : 1;
                }
                len[i] = uint8_t(curr);
            }
            tables[t].build(len, alphaSize);
        }
        if (br.overrun()) throw DataError("truncated");

        // --- Huffman + RUNA/RUNB + inverse MTF ---
        const int nblockMAX = 100000 * level;
        std::vector<uint32_t> tt;
        tt.reserve(std::min(nblockMAX, 1 << 20));
        int32_t unzftab[256] = {0};
        uint8_t mtf[256];
        for (int i = 0; i < 256; i++) mtf[i] = uint8_t(i);
        int groupNo = -1, groupPos = 0;
        const DecodeTable* T = nullptr;
        auto nextSym = [&]() {
            if (groupPos == 0) {
                if (++groupNo >= nSelectors) throw DataError("ran out of selectors");
                groupPos = 50;
                T = &tables[selector[groupNo]];
            }
            groupPos--;
            return T->decode(br);
        };
        int sym = nextSym();
        for (;;) {
            if (sym == EOB) break;
            if (sym == 0 || sym == 1) {
                int es = -1, N = 1;
                do {
                    if (N >= 2 * 1024 * 1024) throw DataError("run too long");
                    es += (sym + 1) * N;
                    N *= 2;
                    sym = nextSym();
                } while (sym == 0 || sym == 1);
                es++;
                uint8_t uc = seqToUnseq[mtf[0]];
                unzftab[uc] += es;
                if (int(tt.size()) + es > nblockMAX) throw DataError("block overflow");
                tt.insert(tt.end(), size_t(es), uint32_t(uc));
                if (br.overrun()) throw DataError("truncated");
            } else {
                if (int(tt.size()) >= nblockMAX) throw DataError("block overflow");
                int nn = sym - 1;
                if (nn >= nInUse) throw DataError("MTF index out of range");
                uint8_t v = mtf[nn];
                std::memmove(mtf + 1, mtf, size_t(nn));
                mtf[0] = v;
                uint8_t uc = seqToUnseq[v];
                unzftab[uc]++;
                tt.push_back(uc);
                sym = nextSym();
            }
        }
        if (br.overrun()) throw DataError("truncated");
        const int nblock = int(tt.size());
        if (origPtr < 0 || origPtr >= nblock) throw DataError("origPtr out of range");

        // --- inverse BWT (bzip2's packed tt: low byte = char, high = link) ---
        int32_t cftab[257];
        cftab[0] = 0;
        for (int i = 1; i <= 256; i++) cftab[i] = cftab[i - 1] + unzftab[i - 1];
        for (int i = 0; i < nblock; i++) {
            uint8_t uc = uint8_t(tt[i] & 0xff);
            tt[cftab[uc]] |= uint32_t(i) << 8;
            cftab[uc]++;
        }
        // --- walk + undo RLE1 + CRC ---
        R.out.reserve(size_t(nblock) + nblock / 4);
        uint32_t tPos = tt[origPtr] >> 8;
        int last = -1, run = 0;
        uint32_t crc = 0xffffffffu;
        for (int k = 0; k < nblock; k++) {
            tPos = tt[tPos];
            uint8_t ch = uint8_t(tPos & 0xff);
            tPos >>= 8;
            if (run == 4) {
                for (int r = 0; r < ch; r++) { R.out.push_back(uint8_t(last)); crc = crcUpdate(crc, uint8_t(last)); }
                run = 0; last = -1;
                continue;
            }
            R.out.push_back(ch);
            crc = crcUpdate(crc, ch);
            if (ch == last) run++; else { last = ch; run = 1; }
        }
        R.crc = ~crc;
        if (R.crc != R.storedCrc) throw DataError("block CRC mismatch");
        R.endBit = br.tell();
        R.ok = true;
    } catch (const DataError& e) {
        R.ok = false;
        R.err = br.overrun() ? "unexpected end of file" : e.what();
        R.out.clear();
    }
    return R;
}

// Every bit offset at which the 48-bit block magic starts.
inline std::vector<uint64_t> scanBlockMagic(const uint8_t* p, size_t n) {
    std::vector<uint64_t> hits;
    if (n < 6) return hits;
    uint64_t w = 0;
    // w holds the last 64 bits read; check all 8 alignments ending in each byte.
    for (size_t i = 0; i < n; i++) {
        w = (w << 8) | p[i];
        if (i < 6) continue;           // need 48 + up to 7 bits of history
        for (int s = 0; s < 8; s++) {
            if (((w >> s) & 0xFFFFFFFFFFFFull) == BLOCK_MAGIC) {
                uint64_t endBit = uint64_t(i + 1) * 8 - s;   // bit after the magic
                hits.push_back(endBit - 48);
            }
        }
    }
    // the first 6 bytes can only hold a magic at offset 0
    if (n >= 6) {
        uint64_t v = 0;
        for (int i = 0; i < 6; i++) v = (v << 8) | p[i];
        if (v == BLOCK_MAGIC) hits.insert(hits.begin(), 0);
    }
    std::sort(hits.begin(), hits.end());
    hits.erase(std::unique(hits.begin(), hits.end()), hits.end());
    return hits;
}

struct DecompressResult {
    bool ok = true;
    std::string err;
    bool trailingGarbage = false;
    uint64_t blocks = 0, streams = 0, bytesOut = 0;
};

class Decompressor {
public:
    using Sink = std::function<void(const uint8_t*, size_t)>;
    explicit Decompressor(int threads) : threads_(std::max(1, threads)) {}

    DecompressResult run(const uint8_t* p, size_t n, const Sink& sink) {
        DecompressResult D;
        p_ = p; n_ = n;
        cache_.clear();
        if (threads_ > 1) { cands_ = scanBlockMagic(p, n); }
        uint64_t pos = 0;
        try {
            for (;;) {
                size_t byte = size_t(pos >> 3);
                bool header = byte + 4 <= n && p[byte] == 'B' && p[byte + 1] == 'Z' && p[byte + 2] == 'h' &&
                              p[byte + 3] >= '1' && p[byte + 3] <= '9';
                if (!header) {
                    if (D.streams == 0) throw DataError(n < 4 ? "file too short" : "not a bzip2 file (bad magic)");
                    if (byte < n) D.trailingGarbage = true;
                    break;
                }
                int level = p[byte + 3] - '0';
                pos += 32;
                uint32_t combined = 0;
                for (;;) {
                    BitReader br(p, n, pos);
                    uint64_t magic = br.get48();
                    if (br.overrun()) throw DataError("unexpected end of file");
                    if (magic == BLOCK_MAGIC) {
                        BlockResult R = block(pos, level);
                        if (!R.ok) throw DataError(R.err);
                        combined = ((combined << 1) | (combined >> 31)) ^ R.crc;
                        if (!R.out.empty()) sink(R.out.data(), R.out.size());
                        D.bytesOut += R.out.size();
                        D.blocks++;
                        pos = R.endBit;
                    } else if (magic == EOS_MAGIC) {
                        uint32_t stored = br.get(32);
                        if (br.overrun()) throw DataError("unexpected end of file");
                        if (stored != combined) throw DataError("stream CRC mismatch");
                        pos = (br.tell() + 7) & ~uint64_t(7);
                        D.streams++;
                        break;
                    } else {
                        throw DataError("bad block header magic");
                    }
                }
                if ((pos >> 3) >= n) break;
            }
        } catch (const DataError& e) {
            D.ok = false;
            D.err = e.what();
        }
        return D;
    }

private:
    BlockResult block(uint64_t magicPos, int level) {
        if (threads_ > 1) {
            auto it = cache_.find(magicPos);
            if (it == cache_.end()) { prefetch(magicPos, level); it = cache_.find(magicPos); }
            if (it != cache_.end()) {
                BlockResult R = std::move(it->second);
                cache_.erase(it);
                if (R.level == level) return R;
            }
        }
        return decodeBlockAt(p_, n_, magicPos + 48, level);
    }
    void prefetch(uint64_t from, int level) {
        // drop stale entries and decode the next batch of candidates in parallel
        cache_.clear();
        auto it = std::lower_bound(cands_.begin(), cands_.end(), from);
        std::vector<uint64_t> batch;
        for (; it != cands_.end() && int(batch.size()) < threads_ * 2; ++it) batch.push_back(*it);
        if (batch.empty()) return;
        std::vector<BlockResult> res(batch.size());
        std::atomic<size_t> next{0};
        auto work = [&]() {
            for (size_t i; (i = next++) < batch.size();) res[i] = decodeBlockAt(p_, n_, batch[i] + 48, level);
        };
        std::vector<std::thread> pool;
        for (int t = 1; t < std::min<int>(threads_, int(batch.size())); t++) pool.emplace_back(work);
        work();
        for (auto& th : pool) th.join();
        for (size_t i = 0; i < batch.size(); i++) cache_[batch[i]] = std::move(res[i]);
    }
    int threads_;
    const uint8_t* p_ = nullptr;
    size_t n_ = 0;
    std::vector<uint64_t> cands_;
    std::map<uint64_t, BlockResult> cache_;
};

} // namespace birch
