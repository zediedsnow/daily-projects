// bzip2 compressor.
//
// Pipeline per block: RLE1 (runs of 4..255 -> 4 bytes + count) is applied as
// bytes stream in, then BWT -> move-to-front -> RUNA/RUNB zero-run coding ->
// up to six Huffman tables chosen per 50-symbol group.
//
// Mode::Exact reproduces bzip2 1.0.8's choices bit for bit (block cut points,
// the table seeding and 4 refinement passes, its Huffman heuristic), so the
// output is byte-identical to `bzip2 -N`.  Mode::Ultra keeps the format but
// searches harder: every table count from 2 to 6, refinement until the real
// encoded size stops shrinking, and optimal length-limited codes.
#pragma once
#include <array>
#include <atomic>
#include <cmath>
#include <cstdio>
#include <functional>
#include <thread>
#include <vector>
#include "bitio.hpp"
#include "bwt.hpp"
#include "huffman.hpp"

namespace birch {

enum class Mode { Exact, Ultra };

struct RawBlock {
    std::vector<uint8_t> data;   // RLE1 output
    uint32_t crc = 0;            // CRC of the original bytes in this block
    std::array<bool, 256> inUse{};
};

struct BlockStats { int nMTF = 0, nGroups = 0, nSelectors = 0; };

// ---------------------------------------------------------------------------
// RLE1 front end, mirroring ADD_CHAR_TO_BLOCK / add_pair_to_block / flush_RL.
class BlockBuilder {
public:
    explicit BlockBuilder(int level) : nblockMAX_(100000 * level - 19) { reset(); }

    // Feeds bytes; calls emit(block) for each block that becomes full.
    template <class Emit> void feed(const uint8_t* p, size_t n, Emit&& emit) {
        for (size_t i = 0; i < n; i++) {
            addChar(p[i]);
            if (int(cur_.data.size()) >= nblockMAX_) { finishBlock(emit); }
        }
    }
    // End of input: flush the pending run and emit the last block (if any data).
    template <class Emit> bool finish(Emit&& emit) {
        if (ch_ < 256) addPair();
        ch_ = 256; len_ = 0;
        if (cur_.data.empty()) return false;
        finishBlock(emit);
        return true;
    }
private:
    void reset() { cur_ = RawBlock(); cur_.data.reserve(nblockMAX_ + 32); crc_ = 0xffffffffu; }
    template <class Emit> void finishBlock(Emit& emit) {
        cur_.crc = ~crc_;
        emit(std::move(cur_));
        reset();
    }
    void put(uint8_t c) { cur_.inUse[c] = true; cur_.data.push_back(c); }
    void addPair() {
        for (int i = 0; i < len_; i++) crc_ = crcUpdate(crc_, uint8_t(ch_));
        if (len_ <= 3) for (int i = 0; i < len_; i++) put(uint8_t(ch_));
        else { for (int i = 0; i < 4; i++) put(uint8_t(ch_)); put(uint8_t(len_ - 4)); }
    }
    void addChar(int c) {
        if (c != ch_ && len_ == 1) {
            crc_ = crcUpdate(crc_, uint8_t(ch_));
            put(uint8_t(ch_));
            ch_ = c;
        } else if (c != ch_ || len_ == 255) {
            if (ch_ < 256) addPair();
            ch_ = c; len_ = 1;
        } else {
            len_++;
        }
    }
    int nblockMAX_;
    RawBlock cur_;
    uint32_t crc_ = 0xffffffffu;
    int ch_ = 256, len_ = 0;
};

// ---------------------------------------------------------------------------
// Block encoder.
constexpr int RUNA = 0, RUNB = 1, G_SIZE = 50;

inline void encodeBlock(const RawBlock& blk, Mode mode, BitWriter& bw, BlockStats* stats = nullptr) {
    const uint8_t* block = blk.data.data();
    const int nblock = int(blk.data.size());

    std::vector<int> ptr;
    int origPtr = cyclicSort(block, nblock, ptr);

    bw.put48(BLOCK_MAGIC);
    bw.put(32, blk.crc);
    bw.put(1, 0);                       // not randomised
    bw.put(24, uint32_t(origPtr));

    // --- MTF + RUNA/RUNB (generateMTFValues) ---
    uint8_t unseqToSeq[256];
    int nInUse = 0;
    for (int i = 0; i < 256; i++) if (blk.inUse[i]) unseqToSeq[i] = uint8_t(nInUse++);
    const int EOB = nInUse + 1, alphaSize = nInUse + 2;
    std::vector<uint16_t> mtfv;
    mtfv.reserve(nblock + 1);
    int32_t mtfFreq[MAX_ALPHA] = {0};
    uint8_t yy[256];
    for (int i = 0; i < nInUse; i++) yy[i] = uint8_t(i);
    int zPend = 0;
    auto flushRun = [&]() {
        if (zPend > 0) {
            zPend--;
            for (;;) {
                int s = (zPend & 1) ? RUNB : RUNA;
                mtfv.push_back(uint16_t(s)); mtfFreq[s]++;
                if (zPend < 2) break;
                zPend = (zPend - 2) / 2;
            }
            zPend = 0;
        }
    };
    for (int i = 0; i < nblock; i++) {
        int j = ptr[i] - 1;
        if (j < 0) j += nblock;
        uint8_t ll = unseqToSeq[block[j]];
        if (yy[0] == ll) { zPend++; continue; }
        flushRun();
        uint8_t tmp = yy[1]; yy[1] = yy[0];
        int k = 1;
        while (ll != tmp) { k++; uint8_t t2 = tmp; tmp = yy[k]; yy[k] = t2; }
        yy[0] = tmp;
        mtfv.push_back(uint16_t(k + 1)); mtfFreq[k + 1]++;
    }
    flushRun();
    mtfv.push_back(uint16_t(EOB)); mtfFreq[EOB]++;
    const int nMTF = int(mtfv.size());

    // --- symbol map ---
    bool inUse16[16];
    for (int i = 0; i < 16; i++) {
        inUse16[i] = false;
        for (int j = 0; j < 16; j++) if (blk.inUse[i * 16 + j]) inUse16[i] = true;
    }
    for (int i = 0; i < 16; i++) bw.put(1, inUse16[i]);
    for (int i = 0; i < 16; i++)
        if (inUse16[i]) for (int j = 0; j < 16; j++) bw.put(1, blk.inUse[i * 16 + j]);

    // --- table selection ---
    struct Plan {
        int nGroups = 0;
        uint8_t len[6][MAX_ALPHA];
        std::vector<uint8_t> selector;
        uint64_t bits = ~0ull;
    };
    auto seed = [&](Plan& P) {
        for (int t = 0; t < 6; t++) for (int v = 0; v < alphaSize; v++) P.len[t][v] = 15;
        int nPart = P.nGroups, remF = nMTF, gs = 0;
        while (nPart > 0) {
            int tFreq = remF / nPart, ge = gs - 1, aFreq = 0;
            while (aFreq < tFreq && ge < alphaSize - 1) { ge++; aFreq += mtfFreq[ge]; }
            if (ge > gs && nPart != P.nGroups && nPart != 1 && ((P.nGroups - nPart) % 2 == 1)) {
                aFreq -= mtfFreq[ge]; ge--;
            }
            for (int v = 0; v < alphaSize; v++) P.len[nPart - 1][v] = (v >= gs && v <= ge) ? 0 : 15;
            nPart--; gs = ge + 1; remF -= aFreq;
        }
    };
    // One refinement pass: assign groups to the cheapest table, then rebuild
    // the tables from the symbols each one was given.
    auto refine = [&](Plan& P, bool optimal) {
        int32_t rfreq[6][MAX_ALPHA];
        for (int t = 0; t < P.nGroups; t++) std::fill(rfreq[t], rfreq[t] + alphaSize, 0);
        P.selector.clear();
        for (int gs = 0; gs < nMTF; gs += G_SIZE) {
            int ge = std::min(gs + G_SIZE, nMTF);
            int cost[6] = {0};
            for (int i = gs; i < ge; i++)
                for (int t = 0; t < P.nGroups; t++) cost[t] += P.len[t][mtfv[i]];
            int bt = 0;
            for (int t = 1; t < P.nGroups; t++) if (cost[t] < cost[bt]) bt = t;
            P.selector.push_back(uint8_t(bt));
            for (int i = gs; i < ge; i++) rfreq[bt][mtfv[i]]++;
        }
        for (int t = 0; t < P.nGroups; t++) {
            if (optimal) optimalLengths(P.len[t], rfreq[t], alphaSize, 17);
            else bzipLengths(P.len[t], rfreq[t], alphaSize, 17);
        }
    };
    auto measure = [&](Plan& P) {
        uint64_t b = 3 + 15;                       // nGroups, nSelectors
        std::array<uint8_t, 6> pos{0, 1, 2, 3, 4, 5};   // selectors: unary MTF
        for (uint8_t s : P.selector) {
            int j = 0; while (pos[j] != s) j++;
            b += j + 1;
            for (int k = j; k > 0; k--) pos[k] = pos[k - 1];
            pos[0] = s;
        }
        for (int t = 0; t < P.nGroups; t++) {
            int curr = P.len[t][0];
            b += 5;
            for (int i = 0; i < alphaSize; i++) { b += 1 + 2 * std::abs(int(P.len[t][i]) - curr); curr = P.len[t][i]; }
        }
        for (size_t g = 0; g < P.selector.size(); g++) {
            int gs = int(g) * G_SIZE, ge = std::min(gs + G_SIZE, nMTF);
            for (int i = gs; i < ge; i++) b += P.len[P.selector[g]][mtfv[i]];
        }
        P.bits = b;
    };

    Plan best;
    if (mode == Mode::Exact) {
        best.nGroups = nMTF < 200 ? 2 : nMTF < 600 ? 3 : nMTF < 1200 ? 4 : nMTF < 2400 ? 5 : 6;
        seed(best);
        for (int iter = 0; iter < 4; iter++) refine(best, false);
    } else {
        // Second seed: order the 50-symbol groups by how "busy" they are
        // (mean log2 of the MTF value; long zero runs are cheap, fresh symbols
        // are expensive) and give each table one quantile of that order.
        const int nGrp = (nMTF + G_SIZE - 1) / G_SIZE;
        std::vector<std::pair<double, int>> busy(nGrp);
        for (int g = 0; g < nGrp; g++) {
            int gs = g * G_SIZE, ge = std::min(gs + G_SIZE, nMTF);
            double s = 0;
            for (int i = gs; i < ge; i++) s += std::log2(double(mtfv[i]) + 1.0);
            busy[g] = {s / (ge - gs), g};
        }
        std::sort(busy.begin(), busy.end());
        auto seedQuantile = [&](Plan& P) {
            int32_t f[6][MAX_ALPHA];
            for (int t = 0; t < P.nGroups; t++) std::fill(f[t], f[t] + alphaSize, 0);
            for (int r = 0; r < nGrp; r++) {
                int t = int(int64_t(r) * P.nGroups / nGrp), g = busy[r].second;
                int gs = g * G_SIZE, ge = std::min(gs + G_SIZE, nMTF);
                for (int i = gs; i < ge; i++) f[t][mtfv[i]]++;
            }
            for (int t = 0; t < P.nGroups; t++) optimalLengths(P.len[t], f[t], alphaSize, 17);
        };
        for (int g = 2; g <= 6; g++) {
            for (int s = 0; s < 2; s++) {
                Plan P; P.nGroups = g;
                if (s == 0) seed(P); else seedQuantile(P);
                refine(P, true);
                measure(P);
                Plan bestG = P;
                for (int iter = 0; iter < 40; iter++) {
                    refine(P, true);
                    measure(P);
                    if (P.bits < bestG.bits) bestG = P;
                    else break;
                }
                if (bestG.bits < best.bits) best = bestG;
            }
        }
    }
    const int nGroups = best.nGroups, nSelectors = int(best.selector.size());

    uint32_t code[6][MAX_ALPHA];
    for (int t = 0; t < nGroups; t++) assignCodes(code[t], best.len[t], alphaSize);

    // --- selectors (MTF, unary) ---
    bw.put(3, uint32_t(nGroups));
    bw.put(15, uint32_t(nSelectors));
    {
        uint8_t pos[6];
        for (int i = 0; i < nGroups; i++) pos[i] = uint8_t(i);
        for (int i = 0; i < nSelectors; i++) {
            uint8_t s = best.selector[i];
            int j = 0; uint8_t tmp = pos[j];
            while (s != tmp) { j++; uint8_t t2 = tmp; tmp = pos[j]; pos[j] = t2; }
            pos[0] = tmp;
            for (int k = 0; k < j; k++) bw.put(1, 1);
            bw.put(1, 0);
        }
    }
    // --- coding tables (delta-coded lengths) ---
    for (int t = 0; t < nGroups; t++) {
        int curr = best.len[t][0];
        bw.put(5, uint32_t(curr));
        for (int i = 0; i < alphaSize; i++) {
            while (curr < best.len[t][i]) { bw.put(2, 2); curr++; }
            while (curr > best.len[t][i]) { bw.put(2, 3); curr--; }
            bw.put(1, 0);
        }
    }
    // --- data ---
    for (int g = 0; g < nSelectors; g++) {
        int gs = g * G_SIZE, ge = std::min(gs + G_SIZE, nMTF);
        const uint8_t* L = best.len[best.selector[g]];
        const uint32_t* C = code[best.selector[g]];
        for (int i = gs; i < ge; i++) bw.put(L[mtfv[i]], C[mtfv[i]]);
    }
    if (stats) *stats = {nMTF, nGroups, nSelectors};
}

// ---------------------------------------------------------------------------
// Whole-stream compressor.  Blocks are cut sequentially (cheap) and encoded
// in parallel; the bit streams are stitched in order, so the output does not
// depend on the thread count.
struct CompressOptions { int level = 9; Mode mode = Mode::Exact; int threads = 1; };

class Compressor {
public:
    using Sink = std::function<void(const uint8_t*, size_t)>;
    Compressor(CompressOptions o, Sink sink) : opt_(o), builder_(o.level), sink_(std::move(sink)) {
        out_.putByte('B'); out_.putByte('Z'); out_.putByte('h'); out_.putByte(uint8_t('0' + o.level));
    }
    void write(const uint8_t* p, size_t n) {
        builder_.feed(p, n, [&](RawBlock&& b) { pending_.push_back(std::move(b)); });
        if (int(pending_.size()) >= batchSize()) encodePending();
    }
    void finish() {
        builder_.finish([&](RawBlock&& b) { pending_.push_back(std::move(b)); });
        encodePending();
        out_.put48(EOS_MAGIC);
        out_.put(32, combined_);
        out_.padToByte();
        drain();
    }
private:
    int batchSize() const { return std::max(1, opt_.threads * 2); }
    void encodePending() {
        size_t n = pending_.size();
        std::vector<BitWriter> enc(n);
        std::atomic<size_t> next{0};
        auto work = [&]() {
            for (size_t i; (i = next++) < n;) encodeBlock(pending_[i], opt_.mode, enc[i]);
        };
        int T = std::min<int>(opt_.threads, int(n));
        std::vector<std::thread> pool;
        for (int t = 1; t < T; t++) pool.emplace_back(work);
        work();
        for (auto& th : pool) th.join();
        for (size_t i = 0; i < n; i++) {
            combined_ = ((combined_ << 1) | (combined_ >> 31)) ^ pending_[i].crc;
            out_.append(enc[i]);
            drain();
        }
        pending_.clear();
    }
    // Hand finished bytes to the sink; a partial byte stays in the writer.
    void drain() {
        if (out_.out.empty()) return;
        sink_(out_.out.data(), out_.out.size());
        out_.out.clear();
    }
    CompressOptions opt_;
    BlockBuilder builder_;
    Sink sink_;
    BitWriter out_;
    std::vector<RawBlock> pending_;
    uint32_t combined_ = 0;
};

} // namespace birch
