//
//  NetworkBeats.cpp
//  foo_jl_bpm_mac
//

#include "bpm/NetworkBeats.h"

#include <algorithm>
#include <cmath>

JL_COMPONENT_BEGIN(bpm)

std::vector<std::int64_t> networkChunkStarts(std::int64_t frames) {
    std::vector<std::int64_t> starts;
    if (frames <= 0) return starts;
    const std::int64_t step = kNetworkChunk - 2 * kNetworkBorder;
    for (std::int64_t s = -kNetworkBorder; s < frames - kNetworkBorder; s += step) starts.push_back(s);
    // The last chunk ends on the piece's end rather than running short
    if (frames > step) starts.back() = frames - (kNetworkChunk - kNetworkBorder);
    return starts;
}

std::int64_t chunkInput(const std::vector<float> &spectrogram, std::int64_t frames, std::int64_t bins, std::int64_t start,
                        std::vector<float> &out) {
    const std::int64_t from = std::max(start, std::int64_t{0}), to = std::min(start + kNetworkChunk, frames);
    const std::int64_t left = std::max(std::int64_t{0}, -start);
    const std::int64_t right = std::max(std::int64_t{0}, std::min(kNetworkBorder, start + kNetworkChunk - frames));
    const std::int64_t rows = left + std::max(std::int64_t{0}, to - from) + right;
    out.assign(static_cast<size_t>(rows * bins), 0.0f);
    for (std::int64_t r = from; r < to; r++) {
        std::copy_n(spectrogram.begin() + r * bins, bins, out.begin() + (left + r - from) * bins);
    }
    return rows;
}

void mergeChunk(const std::vector<float> &chunk, std::int64_t rows, std::int64_t start, std::vector<float> &piece,
                std::vector<bool> &filled) {
    const std::int64_t frames = static_cast<std::int64_t>(piece.size());
    for (std::int64_t i = kNetworkBorder; i < rows - kNetworkBorder; i++) {
        const std::int64_t f = start + i;
        if (f < 0 || f >= frames || filled[static_cast<size_t>(f)]) continue;
        piece[static_cast<size_t>(f)] = chunk[static_cast<size_t>(i)];
        filled[static_cast<size_t>(f)] = true;
    }
}

NetworkChunker::NetworkChunker(std::int64_t bins, Runner run) : bins_(bins), run_(std::move(run)) {}

bool NetworkChunker::runChunk(std::int64_t start) {
    // The rows upstream gives this chunk: zero rows before the piece, the
    // piece's frames, up to the border's worth of zero rows past its end
    const std::int64_t end = received_;
    const std::int64_t from = std::max(start, std::int64_t{0}), to = std::min(start + kNetworkChunk, end);
    const std::int64_t left = std::max(std::int64_t{0}, -start);
    const std::int64_t right = std::max(std::int64_t{0}, std::min(kNetworkBorder, start + kNetworkChunk - end));
    const std::int64_t rows = left + std::max(std::int64_t{0}, to - from) + right;
    input_.assign(static_cast<size_t>(rows * bins_), 0.0f);
    for (std::int64_t r = from; r < to; r++) {
        std::copy_n(stored_.begin() + (r - base_) * bins_, bins_, input_.begin() + (left + r - from) * bins_);
    }
    chunkBeat_.assign(static_cast<size_t>(rows), 0.0f);
    chunkDownbeat_.assign(static_cast<size_t>(rows), 0.0f);
    if (!run_(input_.data(), rows, chunkBeat_.data(), chunkDownbeat_.data())) {
        failed_ = true;
        return false;
    }
    beat_.resize(static_cast<size_t>(end), -1000.0f);
    downbeat_.resize(static_cast<size_t>(end), -1000.0f);
    filled_.resize(static_cast<size_t>(end), false);
    std::vector<bool> filledDown = filled_;
    mergeChunk(chunkBeat_, rows, start, beat_, filled_);
    mergeChunk(chunkDownbeat_, rows, start, downbeat_, filledDown);
    lastRun_ = start;
    return true;
}

bool NetworkChunker::add(const float *frames, std::int64_t count) {
    if (failed_ || count <= 0) return !failed_;
    stored_.insert(stored_.end(), frames, frames + count * bins_);
    received_ += count;
    // A chunk whose frames are all in is never the last one upstream would
    // move back to the piece's end: the next start is still inside the piece
    while (nextStart_ + kNetworkChunk <= received_) {
        if (!runChunk(nextStart_)) return false;
        nextStart_ += kNetworkChunk - 2 * kNetworkBorder;
    }
    // Later chunks start at nextStart_, or for the last one at most a chunk
    // before the end
    const std::int64_t keepFrom = std::max(std::int64_t{0}, std::min(nextStart_, received_ - kNetworkChunk));
    if (keepFrom > base_) {
        stored_.erase(stored_.begin(), stored_.begin() + (keepFrom - base_) * bins_);
        base_ = keepFrom;
    }
    return true;
}

bool NetworkChunker::finish() {
    if (failed_) return false;
    for (std::int64_t start : networkChunkStarts(received_)) {
        if (start > lastRun_ && !runChunk(start)) return false;
    }
    return true;
}

std::vector<double> pickPeaks(const std::vector<float> &logits) {
    constexpr std::int64_t kReach = 3;   // +-70 ms at 50 fps
    const std::int64_t n = static_cast<std::int64_t>(logits.size());
    std::vector<std::int64_t> frames;
    for (std::int64_t k = 0; k < n; k++) {
        const float v = logits[static_cast<size_t>(k)];
        if (!(v > 0.0f)) continue;
        bool peak = true;
        for (std::int64_t j = std::max(std::int64_t{0}, k - kReach); j <= std::min(n - 1, k + kReach) && peak; j++) {
            peak = logits[static_cast<size_t>(j)] <= v;
        }
        if (peak) frames.push_back(k);
    }
    // Adjacent maxima (equal logits) merge as upstream's deduplicate_peaks
    // does: a running mean, the next frame compared against that mean
    std::vector<double> out;
    auto finish = [&](double mean, int count) {
        if (count == 1) {
            const std::int64_t k = static_cast<std::int64_t>(mean);
            if (k > 0 && k + 1 < n) {
                const double l = logits[static_cast<size_t>(k - 1)], c = logits[static_cast<size_t>(k)],
                             r = logits[static_cast<size_t>(k + 1)];
                const double denom = l - 2.0 * c + r;
                if (denom < 0.0) mean += std::clamp(0.5 * (l - r) / denom, -0.5, 0.5);
            }
        }
        out.push_back(mean);
    };
    if (frames.empty()) return out;
    double mean = static_cast<double>(frames[0]);
    int count = 1;
    for (size_t i = 1; i < frames.size(); i++) {
        const double f = static_cast<double>(frames[i]);
        if (f - mean <= 1.0) {
            count++;
            mean += (f - mean) / count;
        } else {
            finish(mean, count);
            mean = f;
            count = 1;
        }
    }
    finish(mean, count);
    return out;
}

RawBeats networkBeats(const std::vector<float> &beatLogits, const std::vector<float> &downbeatLogits) {
    RawBeats raw;
    raw.source = BeatSource::BeatThis;
    for (double f : pickPeaks(beatLogits)) raw.beats.push_back(f / kNetworkFps);
    if (!raw.beats.empty()) {
        for (double f : pickPeaks(downbeatLogits)) {
            const double t = f / kNetworkFps;
            auto it = std::lower_bound(raw.beats.begin(), raw.beats.end(), t);
            double nearest = it == raw.beats.end() ? raw.beats.back() : *it;
            if (it != raw.beats.begin() && (it == raw.beats.end() || t - *(it - 1) <= *it - t)) nearest = *(it - 1);
            if (raw.downbeats.empty() || raw.downbeats.back() != nearest) raw.downbeats.push_back(nearest);
        }
    }
    // How sure the network is of each beat: its probability at the peak
    const std::int64_t n = static_cast<std::int64_t>(beatLogits.size());
    for (double t : raw.beats) {
        const std::int64_t k = std::llround(t * kNetworkFps);
        float best = -1e9f;
        for (std::int64_t i = std::max(std::int64_t{0}, k - 1); i <= std::min(n - 1, k + 1); i++) best = std::max(best, beatLogits[static_cast<size_t>(i)]);
        raw.confidence.push_back(1.0f / (1.0f + std::exp(-best)));
    }
    return raw;
}

JL_COMPONENT_END
