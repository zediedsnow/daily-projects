// Huffman code construction for bzip2.
//
//  * bzipLengths: bzip2 1.0.8's exact heuristic (heap-built Huffman tree with
//    depth tie-breaking; if any code exceeds maxLen, halve all the weights
//    and try again).  Needed for byte-identical output.
//  * optimalLengths: minimum-redundancy codes with a hard length limit via
//    package-merge (Larmore & Hirschberg), used by --ultra.
//  * DecodeTable: bzip2's limit/base/perm decoder, with a 10-bit lookup table
//    in front that is built by *running* that decoder, so even malformed
//    (over-subscribed) tables decode exactly as libbz2 would.
#pragma once
#include <algorithm>
#include <cstdint>
#include <numeric>
#include <vector>
#include "bitio.hpp"

namespace birch {

constexpr int MAX_ALPHA = 258;

inline void bzipLengths(uint8_t* len, const int32_t* freq, int alphaSize, int maxLen) {
    int32_t heap[MAX_ALPHA + 2], weight[MAX_ALPHA * 2], parent[MAX_ALPHA * 2];
    auto weightOf = [](int32_t w) { return w & 0xffffff00; };
    auto depthOf = [](int32_t w) { return w & 0x000000ff; };
    for (int i = 0; i < alphaSize; i++) weight[i + 1] = (freq[i] == 0 ? 1 : freq[i]) << 8;
    for (;;) {
        int nNodes = alphaSize, nHeap = 0;
        heap[0] = 0; weight[0] = 0; parent[0] = -2;
        auto upheap = [&](int z) {
            int tmp = heap[z];
            while (weight[tmp] < weight[heap[z >> 1]]) { heap[z] = heap[z >> 1]; z >>= 1; }
            heap[z] = tmp;
        };
        auto downheap = [&](int z) {
            int tmp = heap[z];
            for (;;) {
                int y = z << 1;
                if (y > nHeap) break;
                if (y < nHeap && weight[heap[y + 1]] < weight[heap[y]]) y++;
                if (weight[tmp] < weight[heap[y]]) break;
                heap[z] = heap[y]; z = y;
            }
            heap[z] = tmp;
        };
        for (int i = 1; i <= alphaSize; i++) { parent[i] = -1; heap[++nHeap] = i; upheap(nHeap); }
        while (nHeap > 1) {
            int n1 = heap[1]; heap[1] = heap[nHeap--]; downheap(1);
            int n2 = heap[1]; heap[1] = heap[nHeap--]; downheap(1);
            nNodes++;
            parent[n1] = parent[n2] = nNodes;
            weight[nNodes] = (weightOf(weight[n1]) + weightOf(weight[n2])) |
                             (1 + std::max(depthOf(weight[n1]), depthOf(weight[n2])));
            parent[nNodes] = -1;
            heap[++nHeap] = nNodes; upheap(nHeap);
        }
        bool tooLong = false;
        for (int i = 1; i <= alphaSize; i++) {
            int j = 0, k = i;
            while (parent[k] >= 0) { k = parent[k]; j++; }
            len[i - 1] = uint8_t(j);
            if (j > maxLen) tooLong = true;
        }
        if (!tooLong) break;
        for (int i = 1; i <= alphaSize; i++) {
            int j = weight[i] >> 8;
            j = 1 + (j / 2);
            weight[i] = j << 8;
        }
    }
}

// Optimal length-limited code lengths (every symbol gets a code, as bzip2
// requires, even when its frequency is zero).
inline void optimalLengths(uint8_t* len, const int32_t* freq, int n, int maxLen) {
    std::vector<int> order(n);
    std::iota(order.begin(), order.end(), 0);
    std::stable_sort(order.begin(), order.end(), [&](int a, int b) { return freq[a] < freq[b]; });

    // Unrestricted Huffman first (two-queue method on sorted weights); this is
    // optimal whenever it already respects the limit, which is almost always.
    {
        std::vector<int64_t> w(2 * n);
        std::vector<int> par(2 * n, -1);
        for (int i = 0; i < n; i++) w[i] = freq[order[i]];
        int leaf = 0, internal = n, nextNode = n;
        auto pick = [&]() {
            if (leaf < n && (internal >= nextNode || w[leaf] <= w[internal])) return leaf++;
            return internal++;
        };
        for (int k = 0; k < n - 1; k++) {
            int a = pick(), b = pick();
            w[nextNode] = w[a] + w[b];
            par[a] = par[b] = nextNode++;
        }
        std::vector<int> depth(2 * n, 0);
        bool ok = true;
        for (int i = nextNode - 2; i >= 0; i--) {
            depth[i] = depth[par[i]] + 1;
            if (i < n && depth[i] > maxLen) ok = false;
        }
        if (ok) { for (int i = 0; i < n; i++) len[order[i]] = uint8_t(depth[i]); return; }
    }

    // Package-merge.  Nodes are leaves or packages of two earlier nodes.
    struct Node { int64_t w; int leaf, a, b; };
    std::vector<Node> nodes;
    std::vector<int> leaves(n);
    for (int i = 0; i < n; i++) { leaves[i] = int(nodes.size()); nodes.push_back({freq[order[i]], i, -1, -1}); }
    std::vector<int> list = leaves;
    for (int level = 1; level < maxLen; level++) {
        std::vector<int> pk;
        for (size_t i = 0; i + 1 < list.size(); i += 2) {
            pk.push_back(int(nodes.size()));
            nodes.push_back({nodes[list[i]].w + nodes[list[i + 1]].w, -1, list[i], list[i + 1]});
        }
        std::vector<int> merged;
        merged.reserve(n + pk.size());
        size_t i = 0, j = 0;
        while (i < leaves.size() || j < pk.size()) {
            if (j >= pk.size() || (i < leaves.size() && nodes[leaves[i]].w <= nodes[pk[j]].w)) merged.push_back(leaves[i++]);
            else merged.push_back(pk[j++]);
        }
        list.swap(merged);
    }
    std::vector<int> cnt(n, 0), stack;
    for (int i = 0; i < 2 * n - 2; i++) {
        stack.push_back(list[i]);
        while (!stack.empty()) {
            int x = stack.back(); stack.pop_back();
            if (nodes[x].leaf >= 0) cnt[nodes[x].leaf]++;
            else { stack.push_back(nodes[x].a); stack.push_back(nodes[x].b); }
        }
    }
    for (int i = 0; i < n; i++) len[order[i]] = uint8_t(cnt[i]);
}

// Canonical code assignment exactly as BZ2_hbAssignCodes.
inline void assignCodes(uint32_t* code, const uint8_t* len, int alphaSize) {
    int minLen = 32, maxLen = 0;
    for (int i = 0; i < alphaSize; i++) { minLen = std::min<int>(minLen, len[i]); maxLen = std::max<int>(maxLen, len[i]); }
    uint32_t vec = 0;
    for (int n = minLen; n <= maxLen; n++) {
        for (int i = 0; i < alphaSize; i++) if (len[i] == n) code[i] = vec++;
        vec <<= 1;
    }
}

struct DecodeTable {
    static constexpr int LOOKUP = 10;
    int32_t limit[23], base[23], perm[MAX_ALPHA];
    int minLen = 0;
    // fast[x] = (len << 16) | symbol, or 0 when the slow path is needed.
    uint32_t fast[1 << LOOKUP];

    void build(const uint8_t* length, int alphaSize) {
        int maxLen = 0; minLen = 32;
        for (int i = 0; i < alphaSize; i++) { maxLen = std::max<int>(maxLen, length[i]); minLen = std::min<int>(minLen, length[i]); }
        std::fill(perm, perm + MAX_ALPHA, 0);
        int pp = 0;
        for (int i = minLen; i <= maxLen; i++)
            for (int j = 0; j < alphaSize; j++) if (length[j] == i) perm[pp++] = j;
        std::fill(base, base + 23, 0);
        for (int i = 0; i < alphaSize; i++) base[length[i] + 1]++;
        for (int i = 1; i < 23; i++) base[i] += base[i - 1];
        std::fill(limit, limit + 23, 0);
        int vec = 0;
        for (int i = minLen; i <= maxLen; i++) {
            vec += (base[i + 1] - base[i]);
            limit[i] = vec - 1;
            vec <<= 1;
        }
        for (int i = minLen + 1; i <= maxLen; i++) base[i] = ((limit[i - 1] + 1) << 1) - base[i];

        for (uint32_t x = 0; x < (1u << LOOKUP); x++) {
            fast[x] = 0;
            int zn = minLen;
            if (zn > LOOKUP) continue;
            int32_t zvec = int32_t(x >> (LOOKUP - zn));
            for (;;) {
                if (zn > 20) break;
                if (zvec <= limit[zn]) {
                    int32_t idx = zvec - base[zn];
                    if (idx >= 0 && idx < MAX_ALPHA) fast[x] = (uint32_t(zn) << 16) | uint32_t(perm[idx]);
                    break;
                }
                zn++;
                if (zn > LOOKUP) break;
                zvec = (zvec << 1) | int32_t((x >> (LOOKUP - zn)) & 1);
            }
        }
    }

    int decode(BitReader& br) const {
        uint32_t e = fast[br.peek(LOOKUP)];
        if (e) { br.skip(int(e >> 16)); return int(e & 0xffff); }
        int zn = minLen;
        int32_t zvec = int32_t(br.get(zn));
        for (;;) {
            if (zn > 20) throw DataError("invalid Huffman code");
            if (zvec <= limit[zn]) break;
            zn++;
            zvec = (zvec << 1) | int32_t(br.bit());
        }
        int32_t idx = zvec - base[zn];
        if (idx < 0 || idx >= MAX_ALPHA) throw DataError("invalid Huffman code");
        return perm[idx];
    }
};

} // namespace birch
