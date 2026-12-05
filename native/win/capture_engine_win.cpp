#include "voxscreen_win_internal.h"

#include <windows.h>
#include <initguid.h>
#include <audioclient.h>
#include <avrt.h>
#include <codecapi.h>
#include <d3d11.h>
#include <dwmapi.h>
#include <dxgi1_2.h>
#include <ksmedia.h>
#include <mfapi.h>
#include <mferror.h>
#include <mfidl.h>
#include <mfreadwrite.h>
#include <mmdeviceapi.h>
#include <propsys.h>
#include <propvarutil.h>
#include <functiondiscoverykeys_devpkey.h>
#include <shellapi.h>
#include <shlobj.h>
#include <shobjidl.h>
#include <wrl/client.h>

#include <algorithm>
#include <atomic>
#include <chrono>
#include <cmath>
#include <cstdint>
#include <cstring>
#include <memory>
#include <mutex>
#include <string>
#include <thread>
#include <vector>

#ifndef PW_RENDERFULLCONTENT
#define PW_RENDERFULLCONTENT 0x00000002
#endif

using Microsoft::WRL::ComPtr;

namespace {

constexpr uint32_t VS_MAX_AUDIO_FRAMES = 32768;
constexpr int64_t HNS_PER_SEC = 10000000LL;
constexpr int64_t HNS_PER_US = 10LL;

struct ScopedComInit {
    HRESULT hr;
    explicit ScopedComInit(DWORD coinit = COINIT_MULTITHREADED) {
        hr = CoInitializeEx(nullptr, coinit);
    }
    ~ScopedComInit() {
        if (SUCCEEDED(hr)) {
            CoUninitialize();
        }
    }
};

struct MonitorEntry {
    HMONITOR hmon;
    RECT rect;
    std::wstring deviceName;
    bool isPrimary;
};

int64_t qpc_now_hns(int64_t qpcFreq) {
    LARGE_INTEGER now{};
    QueryPerformanceCounter(&now);
    // Avoid overflow: split seconds + remainder
    int64_t secs = now.QuadPart / qpcFreq;
    int64_t rem = now.QuadPart % qpcFreq;
    return secs * HNS_PER_SEC + (rem * HNS_PER_SEC) / qpcFreq;
}

std::string hr_to_string(HRESULT hr, const char *context) {
    char buf[256];
    snprintf(buf, sizeof(buf), "%s (HRESULT 0x%08lX)", context, static_cast<unsigned long>(hr));
    return std::string(buf);
}

// Convert WASAPI packet bytes into interleaved stereo float32 frames.
uint32_t extract_wasapi_stereo_f32(
    const BYTE *data,
    uint32_t numFrames,
    DWORD flags,
    const WAVEFORMATEX *wf,
    float *outStereo,
    uint32_t capFrames
) {
    if (!wf || numFrames == 0 || !outStereo || capFrames == 0) {
        return 0;
    }
    uint32_t frames = std::min(numFrames, capFrames);
    if ((flags & AUDCLNT_BUFFERFLAGS_SILENT) != 0 || !data) {
        memset(outStereo, 0, static_cast<size_t>(frames) * 2 * sizeof(float));
        return frames;
    }

    bool isFloat = false;
    bool isPcm = false;
    if (wf->wFormatTag == WAVE_FORMAT_IEEE_FLOAT) {
        isFloat = true;
    } else if (wf->wFormatTag == WAVE_FORMAT_PCM) {
        isPcm = true;
    } else if (wf->wFormatTag == WAVE_FORMAT_EXTENSIBLE && wf->cbSize >= 22) {
        const auto *ext = reinterpret_cast<const WAVEFORMATEXTENSIBLE *>(wf);
        if (IsEqualGUID(ext->SubFormat, KSDATAFORMAT_SUBTYPE_IEEE_FLOAT)) {
            isFloat = true;
        } else if (IsEqualGUID(ext->SubFormat, KSDATAFORMAT_SUBTYPE_PCM)) {
            isPcm = true;
        }
    }

    uint32_t ch = std::max<uint32_t>(1, wf->nChannels);
    uint32_t bits = wf->wBitsPerSample;

    if (isFloat && bits == 32) {
        const auto *src = reinterpret_cast<const float *>(data);
        for (uint32_t i = 0; i < frames; ++i) {
            float l = src[i * ch];
            float r = (ch > 1) ? src[i * ch + 1] : l;
            outStereo[i * 2] = l;
            outStereo[i * 2 + 1] = r;
        }
        return frames;
    }

    if (isPcm && bits == 16) {
        constexpr float kScale = 1.0f / 32768.0f;
        const auto *src = reinterpret_cast<const int16_t *>(data);
        for (uint32_t i = 0; i < frames; ++i) {
            float l = static_cast<float>(src[i * ch]) * kScale;
            float r = (ch > 1) ? (static_cast<float>(src[i * ch + 1]) * kScale) : l;
            outStereo[i * 2] = l;
            outStereo[i * 2 + 1] = r;
        }
        return frames;
    }

    if (isPcm && bits == 32) {
        constexpr float kScale = 1.0f / 2147483648.0f;
        const auto *src = reinterpret_cast<const int32_t *>(data);
        for (uint32_t i = 0; i < frames; ++i) {
            float l = static_cast<float>(src[i * ch]) * kScale;
            float r = (ch > 1) ? (static_cast<float>(src[i * ch + 1]) * kScale) : l;
            outStereo[i * 2] = l;
            outStereo[i * 2 + 1] = r;
        }
        return frames;
    }

    return 0;
}

// Convert interleaved stereo float32 frames into an IMFSample containing 16-bit stereo PCM @ 48kHz.
HRESULT create_mf_pcm16_sample(
    const float *stereoF32,
    uint32_t frames,
    int64_t ptsHns,
    IMFSample **outSample
) {
    if (!stereoF32 || frames == 0 || !outSample) {
        return E_INVALIDARG;
    }
    const DWORD byteLen = frames * VS_CANONICAL_CHANNELS * sizeof(int16_t);
    ComPtr<IMFMediaBuffer> buffer;
    HRESULT hr = MFCreateMemoryBuffer(byteLen, &buffer);
    if (FAILED(hr)) return hr;

    BYTE *dst = nullptr;
    hr = buffer->Lock(&dst, nullptr, nullptr);
    if (FAILED(hr)) return hr;

    auto *pcm = reinterpret_cast<int16_t *>(dst);
    const size_t totalSamples = static_cast<size_t>(frames) * VS_CANONICAL_CHANNELS;
    for (size_t i = 0; i < totalSamples; ++i) {
        float s = std::clamp(stereoF32[i], -1.0f, 1.0f);
        pcm[i] = static_cast<int16_t>(std::lrintf(s * 32767.0f));
    }

    buffer->Unlock();
    buffer->SetCurrentLength(byteLen);

    ComPtr<IMFSample> sample;
    hr = MFCreateSample(&sample);
    if (FAILED(hr)) return hr;

    hr = sample->AddBuffer(buffer.Get());
    if (FAILED(hr)) return hr;

    const int64_t durHns = (static_cast<int64_t>(frames) * HNS_PER_SEC) / VS_CANONICAL_SAMPLE_RATE;
    sample->SetSampleTime(ptsHns);
    sample->SetSampleDuration(durHns);

    *outSample = sample.Detach();
    return S_OK;
}

// Overlay the current Windows cursor onto a top-down BGRA32 DC matching `captureRect`.
void draw_cursor_on_dc(HDC memDC, const RECT &captureRect, int outW, int outH) {
    CURSORINFO ci{};
    ci.cbSize = sizeof(ci);
    if (!GetCursorInfo(&ci) || (ci.flags & CURSOR_SHOWING) == 0 || !ci.hCursor) {
        return;
    }
    int srcW = captureRect.right - captureRect.left;
    int srcH = captureRect.bottom - captureRect.top;
    if (srcW <= 0 || srcH <= 0) return;

    ICONINFO ii{};
    int hotX = 0;
    int hotY = 0;
    if (GetIconInfo(ci.hCursor, &ii)) {
        hotX = static_cast<int>(ii.xHotspot);
        hotY = static_cast<int>(ii.yHotspot);
        if (ii.hbmMask) DeleteObject(ii.hbmMask);
        if (ii.hbmColor) DeleteObject(ii.hbmColor);
    }

    int relX = ci.ptScreenPos.x - captureRect.left - hotX;
    int relY = ci.ptScreenPos.y - captureRect.top - hotY;
    if (relX < -64 || relY < -64 || relX > srcW + 64 || relY > srcH + 64) {
        return;
    }

    int drawX = (relX * outW) / srcW;
    int drawY = (relY * outH) / srcH;
    DrawIconEx(memDC, drawX, drawY, ci.hCursor, 0, 0, 0, nullptr, DI_NORMAL | DI_DEFAULTSIZE);
}

BOOL CALLBACK enum_monitors_proc(HMONITOR hmon, HDC, LPRECT, LPARAM lparam) {
    auto *list = reinterpret_cast<std::vector<MonitorEntry> *>(lparam);
    MONITORINFOEXW mi{};
    mi.cbSize = sizeof(mi);
    if (GetMonitorInfoW(hmon, &mi)) {
        MonitorEntry e{};
        e.hmon = hmon;
        e.rect = mi.rcMonitor;
        e.deviceName = mi.szDevice;
        e.isPrimary = (mi.dwFlags & MONITORINFOF_PRIMARY) != 0;
        list->push_back(std::move(e));
    }
    return TRUE;
}

std::vector<MonitorEntry> enumerate_monitors() {
    std::vector<MonitorEntry> monitors;
    EnumDisplayMonitors(nullptr, nullptr, enum_monitors_proc, reinterpret_cast<LPARAM>(&monitors));
    // Put primary display first
    std::stable_sort(monitors.begin(), monitors.end(), [](const MonitorEntry &a, const MonitorEntry &b) {
        return a.isPrimary && !b.isPrimary;
    });
    return monitors;
}

// =========================================================================
// Idle Microphone Preview Monitor (WASAPI Capture)
// =========================================================================

class VsWinMicMonitor {
public:
    ~VsWinMicMonitor() {
        set_enabled(false, "");
    }

    void set_enabled(bool enabled, const std::string &deviceId) {
        std::lock_guard<std::mutex> lk(mu_);
        if (enabled && running_ && currentDeviceId_ == deviceId) {
            return;
        }
        stop_locked();
        if (!enabled) {
            return;
        }
        currentDeviceId_ = deviceId;
        stopRequested_.store(false);
        running_ = true;
        worker_ = std::thread(&VsWinMicMonitor::thread_main, this, deviceId);
    }

private:
    void stop_locked() {
        stopRequested_.store(true);
        if (worker_.joinable()) {
            worker_.join();
        }
        running_ = false;
        currentDeviceId_.clear();
    }

    void thread_main(std::string deviceId) {
        ScopedComInit com(COINIT_MULTITHREADED);
        ComPtr<IMMDeviceEnumerator> enumerator;
        if (FAILED(CoCreateInstance(
                __uuidof(MMDeviceEnumerator),
                nullptr,
                CLSCTX_ALL,
                IID_PPV_ARGS(&enumerator)))) {
            return;
        }

        ComPtr<IMMDevice> device;
        if (!deviceId.empty()) {
            std::wstring wid = vs_utf8_to_wide(deviceId.c_str());
            enumerator->GetDevice(wid.c_str(), &device);
        }
        if (!device) {
            enumerator->GetDefaultAudioEndpoint(eCapture, eConsole, &device);
        }
        if (!device) {
            return;
        }

        ComPtr<IAudioClient> client;
        if (FAILED(device->Activate(__uuidof(IAudioClient), CLSCTX_ALL, nullptr, &client))) {
            return;
        }

        WAVEFORMATEX *mixFmt = nullptr;
        if (FAILED(client->GetMixFormat(&mixFmt)) || !mixFmt) {
            return;
        }

        const uint32_t sampleRate = mixFmt->nSamplesPerSec;
        HRESULT hr = client->Initialize(
            AUDCLNT_SHAREMODE_SHARED,
            0,
            HNS_PER_SEC / 5, // 200ms buffer
            0,
            mixFmt,
            nullptr
        );
        if (FAILED(hr)) {
            CoTaskMemFree(mixFmt);
            return;
        }

        ComPtr<IAudioCaptureClient> capture;
        hr = client->GetService(IID_PPV_ARGS(&capture));
        if (FAILED(hr)) {
            CoTaskMemFree(mixFmt);
            return;
        }

        if (FAILED(client->Start())) {
            CoTaskMemFree(mixFmt);
            return;
        }

        std::vector<float> scratchIn(VS_MAX_AUDIO_FRAMES * 2, 0.0f);
        while (!stopRequested_.load()) {
            UINT32 packetFrames = 0;
            if (FAILED(capture->GetNextPacketSize(&packetFrames))) {
                break;
            }
            if (packetFrames == 0) {
                Sleep(10);
                continue;
            }
            while (packetFrames > 0 && !stopRequested_.load()) {
                BYTE *data = nullptr;
                UINT32 frames = 0;
                DWORD flags = 0;
                if (FAILED(capture->GetBuffer(&data, &frames, &flags, nullptr, nullptr))) {
                    break;
                }
                uint32_t extracted = extract_wasapi_stereo_f32(
                    data, frames, flags, mixFmt, scratchIn.data(), VS_MAX_AUDIO_FRAMES
                );
                capture->ReleaseBuffer(frames);

                if (extracted > 0) {
                    uint32_t normFrames = 0;
                    uint32_t mixedFrames = 0;
                    int64_t mixedPts = 0;
                    vs_rust_process_audio(
                        VS_STREAM_MICROPHONE,
                        scratchIn.data(),
                        extracted,
                        sampleRate,
                        0,
                        false,
                        nullptr,
                        0,
                        &normFrames,
                        nullptr,
                        0,
                        &mixedFrames,
                        &mixedPts
                    );
                }

                if (FAILED(capture->GetNextPacketSize(&packetFrames))) {
                    break;
                }
            }
        }

        client->Stop();
        CoTaskMemFree(mixFmt);
    }

    std::mutex mu_;
    std::thread worker_;
    std::atomic<bool> stopRequested_{false};
    bool running_{false};
    std::string currentDeviceId_;
};

// =========================================================================
// Main Windows Capture Engine (DXGI/GDI + WASAPI + Media Foundation)
// =========================================================================

class VsWinCaptureEngine {
public:
    ~VsWinCaptureEngine() {
        stop_recording();
    }

    bool start(const VsStartConfig &cfg, std::string &errOut) {
        std::lock_guard<std::mutex> lk(stateMu_);
        if (active_.load() || stopping_.load()) {
            errOut = "A recording is already in progress.";
            return false;
        }

        config_ = cfg;
        outputPath_ = cfg.output_path;
        stopRequested_.store(false);
        paused_.store(false);
        resumePending_.store(false);
        active_.store(true);
        stopping_.store(false);

        if (sessionThread_.joinable()) {
            sessionThread_.join();
        }
        sessionThread_ = std::thread(&VsWinCaptureEngine::session_main, this);
        return true;
    }

    void set_paused(bool paused) {
        std::lock_guard<std::mutex> lk(writerMu_);
        if (!active_.load() || stopping_.load()) {
            return;
        }
        if (paused && !paused_.load()) {
            flush_mixer_locked();
            paused_.store(true);
            resumePending_.store(false);
            pauseAnchorHns_ = lastRawHns_;
        } else if (!paused && paused_.load()) {
            paused_.store(false);
            resumePending_.store(true);
        }
    }

    void stop_recording() {
        {
            std::lock_guard<std::mutex> lk(stateMu_);
            if (!active_.load() || stopping_.load()) {
                return;
            }
            stopping_.store(true);
            stopRequested_.store(true);
        }
        // Detach or join on a helper thread so UI thread never stalls during MP4 finalization
        std::thread([this]() {
            std::lock_guard<std::mutex> lk(stateMu_);
            if (sessionThread_.joinable()) {
                sessionThread_.join();
            }
        }).detach();
    }

private:
    int64_t adjusted_pts_hns_locked(int64_t rawHns) {
        if (resumePending_.load()) {
            if (pauseAnchorHns_ >= 0 && rawHns > pauseAnchorHns_) {
                totalPausedHns_ += (rawHns - pauseAnchorHns_);
            }
            pauseAnchorHns_ = -1;
            resumePending_.store(false);
        }
        int64_t adj = (rawHns - sessionStartHns_) - totalPausedHns_;
        return (adj < 0) ? 0 : adj;
    }

    void flush_mixer_locked() {
        if (!sinkWriter_ || mixedStreamIdx_ == static_cast<DWORD>(-1) || !sessionStarted_) {
            return;
        }
        std::vector<float> mixedBuf(VS_MAX_AUDIO_FRAMES * 2, 0.0f);
        for (int iter = 0; iter < 64; ++iter) {
            uint32_t flushedFrames = 0;
            int64_t flushedPtsUs = 0;
            vs_rust_flush_mixer(mixedBuf.data(), VS_MAX_AUDIO_FRAMES, &flushedFrames, &flushedPtsUs);
            if (flushedFrames == 0) {
                break;
            }
            int64_t ptsHns = flushedPtsUs * HNS_PER_US;
            if (lastMixedPtsHns_ >= 0 && ptsHns <= lastMixedPtsHns_) {
                ptsHns = lastMixedPtsHns_ + (HNS_PER_SEC / VS_CANONICAL_SAMPLE_RATE);
            }
            ComPtr<IMFSample> sample;
            if (SUCCEEDED(create_mf_pcm16_sample(mixedBuf.data(), flushedFrames, ptsHns, &sample))) {
                if (SUCCEEDED(sinkWriter_->WriteSample(mixedStreamIdx_, sample.Get()))) {
                    lastMixedPtsHns_ = ptsHns;
                }
            }
        }
    }

    void handle_audio_chunk(bool isMic, const float *stereoF32, uint32_t frames, uint32_t sampleRate, int64_t rawHns) {
        std::lock_guard<std::mutex> lk(writerMu_);
        if (!sinkWriter_ || stopRequested_.load()) {
            return;
        }

        if (paused_.load()) {
            if (pauseAnchorHns_ < 0) {
                pauseAnchorHns_ = rawHns;
            }
            return;
        }

        const bool canWrite = sessionStarted_;
        int64_t adjHns = 0;
        int64_t adjUs = 0;
        if (canWrite) {
            if (rawHns > lastRawHns_) {
                lastRawHns_ = rawHns;
            }
            adjHns = adjusted_pts_hns_locked(rawHns);
            adjUs = adjHns / HNS_PER_US;
        }

        uint32_t normFrames = 0;
        uint32_t mixedFrames = 0;
        int64_t mixedPtsUs = 0;

        vs_rust_process_audio(
            isMic ? VS_STREAM_MICROPHONE : VS_STREAM_SYSTEM_AUDIO,
            stereoF32,
            frames,
            sampleRate,
            adjUs,
            canWrite,
            scratchNorm_.data(),
            VS_MAX_AUDIO_FRAMES,
            &normFrames,
            scratchMixed_.data(),
            VS_MAX_AUDIO_FRAMES,
            &mixedFrames,
            &mixedPtsUs
        );

        if (!canWrite) {
            return;
        }

        if (config_.audio_mode == VS_AUDIO_MODE_MIXED) {
            if (mixedFrames > 0 && mixedStreamIdx_ != static_cast<DWORD>(-1)) {
                int64_t ptsHns = mixedPtsUs * HNS_PER_US;
                if (lastMixedPtsHns_ >= 0 && ptsHns <= lastMixedPtsHns_) {
                    ptsHns = lastMixedPtsHns_ + (HNS_PER_SEC / VS_CANONICAL_SAMPLE_RATE);
                }
                ComPtr<IMFSample> sample;
                if (SUCCEEDED(create_mf_pcm16_sample(scratchMixed_.data(), mixedFrames, ptsHns, &sample))) {
                    if (SUCCEEDED(sinkWriter_->WriteSample(mixedStreamIdx_, sample.Get()))) {
                        lastMixedPtsHns_ = ptsHns;
                    }
                }
            }
        } else {
            DWORD streamIdx = isMic ? micStreamIdx_ : sysStreamIdx_;
            int64_t &lastTrackPts = isMic ? lastMicPtsHns_ : lastSysPtsHns_;
            if (normFrames > 0 && streamIdx != static_cast<DWORD>(-1)) {
                int64_t ptsHns = adjHns;
                if (lastTrackPts >= 0 && ptsHns <= lastTrackPts) {
                    ptsHns = lastTrackPts + (HNS_PER_SEC / VS_CANONICAL_SAMPLE_RATE);
                }
                ComPtr<IMFSample> sample;
                if (SUCCEEDED(create_mf_pcm16_sample(scratchNorm_.data(), normFrames, ptsHns, &sample))) {
                    if (SUCCEEDED(sinkWriter_->WriteSample(streamIdx, sample.Get()))) {
                        lastTrackPts = ptsHns;
                    }
                }
            }
        }
    }

    void audio_capture_thread(bool isMic, std::string deviceId, int64_t qpcFreq) {
        ScopedComInit com(COINIT_MULTITHREADED);

        ComPtr<IMMDeviceEnumerator> enumerator;
        if (FAILED(CoCreateInstance(
                __uuidof(MMDeviceEnumerator),
                nullptr,
                CLSCTX_ALL,
                IID_PPV_ARGS(&enumerator)))) {
            return;
        }

        ComPtr<IMMDevice> device;
        if (isMic) {
            if (!deviceId.empty()) {
                std::wstring wid = vs_utf8_to_wide(deviceId.c_str());
                enumerator->GetDevice(wid.c_str(), &device);
            }
            if (!device) {
                enumerator->GetDefaultAudioEndpoint(eCapture, eConsole, &device);
            }
        } else {
            enumerator->GetDefaultAudioEndpoint(eRender, eConsole, &device);
        }
        if (!device) {
            return;
        }

        ComPtr<IAudioClient> client;
        if (FAILED(device->Activate(__uuidof(IAudioClient), CLSCTX_ALL, nullptr, &client))) {
            return;
        }

        WAVEFORMATEX *mixFmt = nullptr;
        if (FAILED(client->GetMixFormat(&mixFmt)) || !mixFmt) {
            return;
        }

        const uint32_t sampleRate = mixFmt->nSamplesPerSec;
        const DWORD streamFlags = isMic ? 0 : AUDCLNT_STREAMFLAGS_LOOPBACK;
        HRESULT hr = client->Initialize(
            AUDCLNT_SHAREMODE_SHARED,
            streamFlags,
            HNS_PER_SEC / 5,
            0,
            mixFmt,
            nullptr
        );
        if (FAILED(hr)) {
            CoTaskMemFree(mixFmt);
            return;
        }

        ComPtr<IAudioCaptureClient> capture;
        hr = client->GetService(IID_PPV_ARGS(&capture));
        if (FAILED(hr)) {
            CoTaskMemFree(mixFmt);
            return;
        }

        if (FAILED(client->Start())) {
            CoTaskMemFree(mixFmt);
            return;
        }

        std::vector<float> localIn(VS_MAX_AUDIO_FRAMES * 2, 0.0f);
        while (!stopRequested_.load()) {
            UINT32 packetFrames = 0;
            if (FAILED(capture->GetNextPacketSize(&packetFrames))) {
                break;
            }
            if (packetFrames == 0) {
                Sleep(5);
                continue;
            }
            while (packetFrames > 0 && !stopRequested_.load()) {
                BYTE *data = nullptr;
                UINT32 frames = 0;
                DWORD flags = 0;
                if (FAILED(capture->GetBuffer(&data, &frames, &flags, nullptr, nullptr))) {
                    break;
                }
                int64_t rawHns = qpc_now_hns(qpcFreq);
                uint32_t extracted = extract_wasapi_stereo_f32(
                    data, frames, flags, mixFmt, localIn.data(), VS_MAX_AUDIO_FRAMES
                );
                capture->ReleaseBuffer(frames);

                if (extracted > 0) {
                    handle_audio_chunk(isMic, localIn.data(), extracted, sampleRate, rawHns);
                }

                if (FAILED(capture->GetNextPacketSize(&packetFrames))) {
                    break;
                }
            }
        }

        client->Stop();
        CoTaskMemFree(mixFmt);
    }

    HRESULT add_aac_stream(DWORD bitrate, DWORD &outStreamIdx) {
        ComPtr<IMFMediaType> outType;
        HRESULT hr = MFCreateMediaType(&outType);
        if (FAILED(hr)) return hr;
        outType->SetGUID(MF_MT_MAJOR_TYPE, MFMediaType_Audio);
        outType->SetGUID(MF_MT_SUBTYPE, MFAudioFormat_AAC);
        outType->SetUINT32(MF_MT_AUDIO_BITS_PER_SAMPLE, 16);
        outType->SetUINT32(MF_MT_AUDIO_SAMPLES_PER_SECOND, VS_CANONICAL_SAMPLE_RATE);
        outType->SetUINT32(MF_MT_AUDIO_NUM_CHANNELS, VS_CANONICAL_CHANNELS);
        outType->SetUINT32(MF_MT_AUDIO_AVG_BYTES_PER_SECOND, bitrate / 8);
        outType->SetUINT32(MF_MT_AAC_PAYLOAD_TYPE, 0);
        outType->SetUINT32(MF_MT_AAC_AUDIO_PROFILE_LEVEL_INDICATION, 0x29);

        hr = sinkWriter_->AddStream(outType.Get(), &outStreamIdx);
        if (FAILED(hr)) return hr;

        ComPtr<IMFMediaType> inType;
        hr = MFCreateMediaType(&inType);
        if (FAILED(hr)) return hr;
        inType->SetGUID(MF_MT_MAJOR_TYPE, MFMediaType_Audio);
        inType->SetGUID(MF_MT_SUBTYPE, MFAudioFormat_PCM);
        inType->SetUINT32(MF_MT_AUDIO_BITS_PER_SAMPLE, 16);
        inType->SetUINT32(MF_MT_AUDIO_SAMPLES_PER_SECOND, VS_CANONICAL_SAMPLE_RATE);
        inType->SetUINT32(MF_MT_AUDIO_NUM_CHANNELS, VS_CANONICAL_CHANNELS);
        const UINT32 blockAlign = VS_CANONICAL_CHANNELS * sizeof(int16_t);
        inType->SetUINT32(MF_MT_AUDIO_BLOCK_ALIGNMENT, blockAlign);
        inType->SetUINT32(MF_MT_AUDIO_AVG_BYTES_PER_SECOND, VS_CANONICAL_SAMPLE_RATE * blockAlign);

        return sinkWriter_->SetInputMediaType(outStreamIdx, inType.Get(), nullptr);
    }

    void session_main() {
        ScopedComInit com(COINIT_MULTITHREADED);

        HRESULT mfHr = MFStartup(MF_VERSION);
        if (FAILED(mfHr)) {
            finish_with_error(hr_to_string(mfHr, "MFStartup failed"));
            return;
        }

        LARGE_INTEGER freqLi{};
        QueryPerformanceFrequency(&freqLi);
        const int64_t qpcFreq = (freqLi.QuadPart > 0) ? freqLi.QuadPart : 10000000LL;

        // 1. Resolve capture target rectangle / HWND
        RECT captureRect{0, 0, GetSystemMetrics(SM_CXSCREEN), GetSystemMetrics(SM_CYSCREEN)};
        HWND targetHwnd = nullptr;
        std::wstring targetMonitorName;
        bool isWindowMode = (config_.source_kind == VS_SOURCE_WINDOW && config_.source_id != 0);

        if (isWindowMode) {
            targetHwnd = reinterpret_cast<HWND>(static_cast<uintptr_t>(config_.source_id));
            if (!IsWindow(targetHwnd)) {
                MFShutdown();
                finish_with_error("Selected window is no longer available.");
                return;
            }
            GetWindowRect(targetHwnd, &captureRect);
        } else {
            auto monitors = enumerate_monitors();
            if (!monitors.empty()) {
                size_t idx = 0;
                if (config_.source_id > 0 && static_cast<size_t>(config_.source_id - 1) < monitors.size()) {
                    idx = static_cast<size_t>(config_.source_id - 1);
                }
                captureRect = monitors[idx].rect;
                targetMonitorName = monitors[idx].deviceName;
            }
        }

        int srcW = std::max(64, static_cast<int>(captureRect.right - captureRect.left));
        int srcH = std::max(64, static_cast<int>(captureRect.bottom - captureRect.top));
        int outW = srcW;
        int outH = srcH;
        if (outW > 3840) {
            double ratio = 3840.0 / static_cast<double>(outW);
            outW = 3840;
            outH = static_cast<int>(std::llround(static_cast<double>(outH) * ratio));
        }
        if (outH > 2160) {
            double ratio = 2160.0 / static_cast<double>(outH);
            outH = 2160;
            outW = static_cast<int>(std::llround(static_cast<double>(outW) * ratio));
        }
        outW = std::max(64, outW & ~1);
        outH = std::max(64, outH & ~1);

        const uint32_t fps = (config_.fps == 30) ? 30 : 60;
        const int64_t frameDurHns = HNS_PER_SEC / static_cast<int64_t>(fps);

        // 2. Create IMFSinkWriter (MP4 with Hardware H.264 + AAC)
        std::wstring wideOut = vs_utf8_to_wide(outputPath_.c_str());
        DeleteFileW(wideOut.c_str());

        ComPtr<IMFAttributes> writerAttrs;
        MFCreateAttributes(&writerAttrs, 3);
        if (writerAttrs) {
            writerAttrs->SetUINT32(MF_READWRITE_ENABLE_HARDWARE_TRANSFORMS, TRUE);
            writerAttrs->SetUINT32(MF_LOW_LATENCY, TRUE);
            writerAttrs->SetGUID(MF_TRANSCODE_CONTAINERTYPE, MFTranscodeContainerType_MPEG4);
        }

        ComPtr<IMFSinkWriter> writer;
        HRESULT hr = MFCreateSinkWriterFromURL(wideOut.c_str(), nullptr, writerAttrs.Get(), &writer);
        if (FAILED(hr) || !writer) {
            MFShutdown();
            finish_with_error(hr_to_string(hr, "Failed to create Media Foundation MP4 writer"));
            return;
        }

        // Video output type (H.264)
        double pixelsPerSec = static_cast<double>(outW) * static_cast<double>(outH) * static_cast<double>(fps);
        uint32_t bitrate = static_cast<uint32_t>(std::clamp(pixelsPerSec * 0.08, 4500000.0, 22000000.0));

        ComPtr<IMFMediaType> videoOutType;
        MFCreateMediaType(&videoOutType);
        videoOutType->SetGUID(MF_MT_MAJOR_TYPE, MFMediaType_Video);
        videoOutType->SetGUID(MF_MT_SUBTYPE, MFVideoFormat_H264);
        videoOutType->SetUINT32(MF_MT_AVG_BITRATE, bitrate);
        videoOutType->SetUINT32(MF_MT_INTERLACE_MODE, MFVideoInterlace_Progressive);
        videoOutType->SetUINT32(MF_MT_MPEG2_PROFILE, eAVEncH264VProfile_High);
        MFSetAttributeSize(videoOutType.Get(), MF_MT_FRAME_SIZE, static_cast<UINT32>(outW), static_cast<UINT32>(outH));
        MFSetAttributeRatio(videoOutType.Get(), MF_MT_FRAME_RATE, fps, 1);
        MFSetAttributeRatio(videoOutType.Get(), MF_MT_PIXEL_ASPECT_RATIO, 1, 1);

        DWORD videoIdx = static_cast<DWORD>(-1);
        hr = writer->AddStream(videoOutType.Get(), &videoIdx);
        if (FAILED(hr)) {
            MFShutdown();
            finish_with_error(hr_to_string(hr, "Failed to add H.264 video stream"));
            return;
        }

        // Video input type (Top-down BGRA32 / RGB32)
        ComPtr<IMFMediaType> videoInType;
        MFCreateMediaType(&videoInType);
        videoInType->SetGUID(MF_MT_MAJOR_TYPE, MFMediaType_Video);
        videoInType->SetGUID(MF_MT_SUBTYPE, MFVideoFormat_RGB32);
        videoInType->SetUINT32(MF_MT_INTERLACE_MODE, MFVideoInterlace_Progressive);
        videoInType->SetUINT32(MF_MT_DEFAULT_STRIDE, static_cast<UINT32>(outW * 4));
        MFSetAttributeSize(videoInType.Get(), MF_MT_FRAME_SIZE, static_cast<UINT32>(outW), static_cast<UINT32>(outH));
        MFSetAttributeRatio(videoInType.Get(), MF_MT_FRAME_RATE, fps, 1);
        MFSetAttributeRatio(videoInType.Get(), MF_MT_PIXEL_ASPECT_RATIO, 1, 1);

        hr = writer->SetInputMediaType(videoIdx, videoInType.Get(), nullptr);
        if (FAILED(hr)) {
            MFShutdown();
            finish_with_error(hr_to_string(hr, "Failed to set RGB32 video input format"));
            return;
        }

        // Reset session state inside writerMu_
        {
            std::lock_guard<std::mutex> lk(writerMu_);
            sinkWriter_ = writer;
            videoStreamIdx_ = videoIdx;
            mixedStreamIdx_ = static_cast<DWORD>(-1);
            sysStreamIdx_ = static_cast<DWORD>(-1);
            micStreamIdx_ = static_cast<DWORD>(-1);
            sessionStarted_ = false;
            sessionStartHns_ = 0;
            totalPausedHns_ = 0;
            pauseAnchorHns_ = -1;
            lastRawHns_ = -1;
            lastVideoPtsHns_ = -1;
            lastMixedPtsHns_ = -1;
            lastSysPtsHns_ = -1;
            lastMicPtsHns_ = -1;
            scratchNorm_.assign(VS_MAX_AUDIO_FRAMES * 2, 0.0f);
            scratchMixed_.assign(VS_MAX_AUDIO_FRAMES * 2, 0.0f);

            const bool anyAudio = config_.capture_system_audio || config_.capture_microphone;
            if (anyAudio) {
                if (config_.audio_mode == VS_AUDIO_MODE_MIXED) {
                    add_aac_stream(192000, mixedStreamIdx_);
                } else {
                    if (config_.capture_system_audio) {
                        add_aac_stream(192000, sysStreamIdx_);
                    }
                    if (config_.capture_microphone) {
                        add_aac_stream(128000, micStreamIdx_);
                    }
                }
            }
        }

        hr = writer->BeginWriting();
        if (FAILED(hr)) {
            {
                std::lock_guard<std::mutex> lk(writerMu_);
                sinkWriter_.Reset();
            }
            MFShutdown();
            finish_with_error(hr_to_string(hr, "IMFSinkWriter::BeginWriting failed"));
            return;
        }

        // 3. Prepare DXGI Desktop Duplication (for display mode) + GDI top-down DIB fallback
        ComPtr<ID3D11Device> d3dDevice;
        ComPtr<ID3D11DeviceContext> d3dCtx;
        ComPtr<IDXGIOutputDuplication> duplication;
        ComPtr<ID3D11Texture2D> stagingTex;
        bool useDxgi = false;

        if (!isWindowMode && outW == srcW && outH == srcH) {
            D3D_FEATURE_LEVEL fl{};
            if (SUCCEEDED(D3D11CreateDevice(
                    nullptr, D3D_DRIVER_TYPE_HARDWARE, nullptr, 0,
                    nullptr, 0, D3D11_SDK_VERSION, &d3dDevice, &fl, &d3dCtx))) {
                ComPtr<IDXGIDevice> dxgiDev;
                ComPtr<IDXGIAdapter> adapter;
                if (SUCCEEDED(d3dDevice.As(&dxgiDev)) && SUCCEEDED(dxgiDev->GetAdapter(&adapter))) {
                    for (UINT o = 0;; ++o) {
                        ComPtr<IDXGIOutput> output;
                        if (adapter->EnumOutputs(o, &output) == DXGI_ERROR_NOT_FOUND) break;
                        DXGI_OUTPUT_DESC od{};
                        output->GetDesc(&od);
                        if (!targetMonitorName.empty() && targetMonitorName != od.DeviceName) {
                            continue;
                        }
                        ComPtr<IDXGIOutput1> out1;
                        if (SUCCEEDED(output.As(&out1)) &&
                            SUCCEEDED(out1->DuplicateOutput(d3dDevice.Get(), &duplication))) {
                            D3D11_TEXTURE2D_DESC td{};
                            td.Width = static_cast<UINT>(outW);
                            td.Height = static_cast<UINT>(outH);
                            td.MipLevels = 1;
                            td.ArraySize = 1;
                            td.Format = DXGI_FORMAT_B8G8R8A8_UNORM;
                            td.SampleDesc.Count = 1;
                            td.Usage = D3D11_USAGE_STAGING;
                            td.CPUAccessFlags = D3D11_CPU_ACCESS_READ;
                            if (SUCCEEDED(d3dDevice->CreateTexture2D(&td, nullptr, &stagingTex))) {
                                useDxgi = true;
                            }
                        }
                        break;
                    }
                }
            }
        }

        // Top-down BGRA32 DIB for GDI capture & cursor compositing
        HDC screenDC = GetDC(nullptr);
        HDC memDC = CreateCompatibleDC(screenDC);
        BITMAPINFO bmi{};
        bmi.bmiHeader.biSize = sizeof(BITMAPINFOHEADER);
        bmi.bmiHeader.biWidth = outW;
        bmi.bmiHeader.biHeight = -outH; // Negative height => top-down BGRA32!
        bmi.bmiHeader.biPlanes = 1;
        bmi.bmiHeader.biBitCount = 32;
        bmi.bmiHeader.biCompression = BI_RGB;

        void *dibBits = nullptr;
        HBITMAP hBitmap = CreateDIBSection(screenDC, &bmi, DIB_RGB_COLORS, &dibBits, nullptr, 0);
        HGDIOBJ oldObj = hBitmap ? SelectObject(memDC, hBitmap) : nullptr;
        SetStretchBltMode(memDC, HALFTONE);

        // 4. Launch WASAPI audio capture threads
        std::thread sysAudioThread;
        std::thread micAudioThread;
        if (config_.capture_system_audio) {
            sysAudioThread = std::thread(&VsWinCaptureEngine::audio_capture_thread, this, false, std::string(), qpcFreq);
        }
        if (config_.capture_microphone) {
            micAudioThread = std::thread(
                &VsWinCaptureEngine::audio_capture_thread,
                this,
                true,
                std::string(config_.mic_device_id),
                qpcFreq
            );
        }

        vs_rust_on_capture_started();

        // 5. Video capture loop paced to target FPS
        const DWORD stride = static_cast<DWORD>(outW * 4);
        const DWORD frameBytes = stride * static_cast<DWORD>(outH);
        bool haveInitialFrame = false;

        int64_t nextFrameHns = qpc_now_hns(qpcFreq);
        while (!stopRequested_.load()) {
            int64_t nowHns = qpc_now_hns(qpcFreq);
            if (nowHns < nextFrameHns) {
                int64_t waitMs = (nextFrameHns - nowHns) / 10000LL;
                if (waitMs > 1) {
                    Sleep(static_cast<DWORD>(std::min<int64_t>(waitMs - 1, 20)));
                    continue;
                }
            }
            nextFrameHns = std::max(nowHns + frameDurHns, nextFrameHns + frameDurHns);

            if (paused_.load()) {
                std::lock_guard<std::mutex> lk(writerMu_);
                if (pauseAnchorHns_ < 0) {
                    pauseAnchorHns_ = nowHns;
                }
                continue;
            }

            if (!dibBits) {
                break;
            }

            bool capturedNewPixels = false;
            if (useDxgi && duplication && stagingTex) {
                ComPtr<IDXGIResource> desktopRes;
                DXGI_OUTDUPL_FRAME_INFO frameInfo{};
                HRESULT duplHr = duplication->AcquireNextFrame(0, &frameInfo, &desktopRes);
                if (SUCCEEDED(duplHr) && desktopRes) {
                    ComPtr<ID3D11Texture2D> gpuTex;
                    if (SUCCEEDED(desktopRes.As(&gpuTex))) {
                        d3dCtx->CopyResource(stagingTex.Get(), gpuTex.Get());
                        D3D11_MAPPED_SUBRESOURCE mapped{};
                        if (SUCCEEDED(d3dCtx->Map(stagingTex.Get(), 0, D3D11_MAP_READ, 0, &mapped))) {
                            auto *dstBytes = static_cast<uint8_t *>(dibBits);
                            const auto *srcBytes = static_cast<const uint8_t *>(mapped.pData);
                            for (int row = 0; row < outH; ++row) {
                                memcpy(dstBytes + row * stride, srcBytes + row * mapped.RowPitch, stride);
                            }
                            d3dCtx->Unmap(stagingTex.Get(), 0);
                            draw_cursor_on_dc(memDC, captureRect, outW, outH);
                            capturedNewPixels = true;
                            haveInitialFrame = true;
                        }
                    }
                    duplication->ReleaseFrame();
                } else if (duplHr == DXGI_ERROR_WAIT_TIMEOUT) {
                    // Screen unchanged; reuse last DIB frame if we already captured at least one
                    capturedNewPixels = haveInitialFrame;
                } else {
                    // Fallback seamlessly to GDI if DXGI access was lost (e.g., UAC / mode change)
                    useDxgi = false;
                }
            }

            if (!capturedNewPixels) {
                if (isWindowMode && targetHwnd && IsWindow(targetHwnd)) {
                    RECT wr{};
                    GetWindowRect(targetHwnd, &wr);
                    int ww = std::max(1, static_cast<int>(wr.right - wr.left));
                    int wh = std::max(1, static_cast<int>(wr.bottom - wr.top));
                    if (ww == outW && wh == outH) {
                        if (!PrintWindow(targetHwnd, memDC, PW_RENDERFULLCONTENT)) {
                            BitBlt(memDC, 0, 0, outW, outH, screenDC, wr.left, wr.top, SRCCOPY | CAPTUREBLT);
                        }
                    } else {
                        StretchBlt(memDC, 0, 0, outW, outH, screenDC, wr.left, wr.top, ww, wh, SRCCOPY | CAPTUREBLT);
                    }
                    draw_cursor_on_dc(memDC, wr, outW, outH);
                    haveInitialFrame = true;
                } else {
                    if (srcW == outW && srcH == outH) {
                        BitBlt(memDC, 0, 0, outW, outH, screenDC, captureRect.left, captureRect.top, SRCCOPY | CAPTUREBLT);
                    } else {
                        StretchBlt(
                            memDC, 0, 0, outW, outH,
                            screenDC, captureRect.left, captureRect.top, srcW, srcH,
                            SRCCOPY | CAPTUREBLT
                        );
                    }
                    draw_cursor_on_dc(memDC, captureRect, outW, outH);
                    haveInitialFrame = true;
                }
            }

            if (!haveInitialFrame) {
                continue;
            }

            ComPtr<IMFMediaBuffer> buf;
            if (FAILED(MFCreateMemoryBuffer(frameBytes, &buf))) {
                continue;
            }
            BYTE *dstPtr = nullptr;
            if (SUCCEEDED(buf->Lock(&dstPtr, nullptr, nullptr))) {
                memcpy(dstPtr, dibBits, frameBytes);
                buf->Unlock();
                buf->SetCurrentLength(frameBytes);
            }

            ComPtr<IMFSample> sample;
            if (FAILED(MFCreateSample(&sample))) {
                continue;
            }
            sample->AddBuffer(buf.Get());

            std::lock_guard<std::mutex> lk(writerMu_);
            if (paused_.load() || !sinkWriter_) {
                continue;
            }
            if (!sessionStarted_) {
                sessionStartHns_ = nowHns;
                totalPausedHns_ = 0;
                sessionStarted_ = true;
            }
            if (nowHns > lastRawHns_) {
                lastRawHns_ = nowHns;
            }
            int64_t adjHns = adjusted_pts_hns_locked(nowHns);
            if (lastVideoPtsHns_ >= 0 && adjHns <= lastVideoPtsHns_) {
                adjHns = lastVideoPtsHns_ + 10000LL;
            }
            sample->SetSampleTime(adjHns);
            sample->SetSampleDuration(frameDurHns);
            if (SUCCEEDED(sinkWriter_->WriteSample(videoStreamIdx_, sample.Get()))) {
                lastVideoPtsHns_ = adjHns;
            }
        }

        // 6. Stop audio threads cleanly before finalizing MP4
        stopRequested_.store(true);
        if (sysAudioThread.joinable()) sysAudioThread.join();
        if (micAudioThread.joinable()) micAudioThread.join();

        if (oldObj) SelectObject(memDC, oldObj);
        if (hBitmap) DeleteObject(hBitmap);
        if (memDC) DeleteDC(memDC);
        if (screenDC) ReleaseDC(nullptr, screenDC);

        bool finalizeOk = false;
        std::string finalizeErr;
        {
            std::lock_guard<std::mutex> lk(writerMu_);
            if (sinkWriter_ && sessionStarted_) {
                flush_mixer_locked();
                HRESULT finHr = sinkWriter_->Finalize();
                if (SUCCEEDED(finHr)) {
                    finalizeOk = true;
                } else {
                    finalizeErr = hr_to_string(finHr, "Failed to finalize MP4 recording");
                }
            } else {
                finalizeErr = "No video frames were captured.";
            }
            sinkWriter_.Reset();
        }

        MFShutdown();

        std::string savedPath = outputPath_;
        active_.store(false);
        stopping_.store(false);

        vs_rust_on_capture_stopped(
            finalizeOk,
            finalizeOk ? savedPath.c_str() : "",
            finalizeOk ? "" : finalizeErr.c_str()
        );
    }

    void finish_with_error(const std::string &err) {
        active_.store(false);
        stopping_.store(false);
        vs_rust_on_capture_stopped(false, "", err.c_str());
    }

    std::mutex stateMu_;
    std::mutex writerMu_;
    std::thread sessionThread_;

    VsStartConfig config_{};
    std::string outputPath_;
    std::atomic<bool> active_{false};
    std::atomic<bool> stopping_{false};
    std::atomic<bool> stopRequested_{false};
    std::atomic<bool> paused_{false};
    std::atomic<bool> resumePending_{false};

    ComPtr<IMFSinkWriter> sinkWriter_;
    DWORD videoStreamIdx_{static_cast<DWORD>(-1)};
    DWORD mixedStreamIdx_{static_cast<DWORD>(-1)};
    DWORD sysStreamIdx_{static_cast<DWORD>(-1)};
    DWORD micStreamIdx_{static_cast<DWORD>(-1)};

    bool sessionStarted_{false};
    int64_t sessionStartHns_{0};
    int64_t totalPausedHns_{0};
    int64_t pauseAnchorHns_{-1};
    int64_t lastRawHns_{-1};
    int64_t lastVideoPtsHns_{-1};
    int64_t lastMixedPtsHns_{-1};
    int64_t lastSysPtsHns_{-1};
    int64_t lastMicPtsHns_{-1};

    std::vector<float> scratchNorm_;
    std::vector<float> scratchMixed_;
};

VsWinCaptureEngine &win_engine() {
    static VsWinCaptureEngine inst;
    return inst;
}

VsWinMicMonitor &win_mic_monitor() {
    static VsWinMicMonitor inst;
    return inst;
}

struct WindowEnumCtx {
    DWORD myPid;
    std::vector<VsSourceItem> *items;
};

BOOL CALLBACK enum_windows_proc(HWND hwnd, LPARAM lparam) {
    auto *ctx = reinterpret_cast<WindowEnumCtx *>(lparam);
    if (!IsWindowVisible(hwnd) || IsIconic(hwnd)) {
        return TRUE;
    }
    DWORD pid = 0;
    GetWindowThreadProcessId(hwnd, &pid);
    if (pid == ctx->myPid) {
        return TRUE;
    }
    LONG_PTR exStyle = GetWindowLongPtrW(hwnd, GWL_EXSTYLE);
    if ((exStyle & WS_EX_TOOLWINDOW) != 0) {
        return TRUE;
    }
    BOOL cloaked = FALSE;
    if (SUCCEEDED(DwmGetWindowAttribute(hwnd, DWMWA_CLOAKED, &cloaked, sizeof(cloaked))) && cloaked) {
        return TRUE;
    }

    int len = GetWindowTextLengthW(hwnd);
    if (len <= 0) {
        return TRUE;
    }
    RECT rc{};
    if (!GetWindowRect(hwnd, &rc)) {
        return TRUE;
    }
    int w = rc.right - rc.left;
    int h = rc.bottom - rc.top;
    if (w < 120 || h < 80) {
        return TRUE;
    }

    std::wstring title(static_cast<size_t>(len) + 1, L'\0');
    GetWindowTextW(hwnd, title.data(), len + 1);
    title.resize(wcslen(title.c_str()));
    if (title.empty() || title == L"Program Manager") {
        return TRUE;
    }

    VsSourceItem item{};
    item.kind = VS_SOURCE_WINDOW;
    item.source_id = static_cast<uint32_t>(reinterpret_cast<uintptr_t>(hwnd));
    item.width = static_cast<uint32_t>(w);
    item.height = static_cast<uint32_t>(h);
    vs_copy_utf8("Window: " + vs_wide_to_utf8(title.c_str()), item.title, sizeof(item.title));
    char sub[64];
    snprintf(sub, sizeof(sub), "%d x %d", w, h);
    vs_copy_utf8(sub, item.subtitle, sizeof(item.subtitle));
    ctx->items->push_back(item);
    return TRUE;
}

} // namespace

// =========================================================================
// Shared Windows String Helpers
// =========================================================================

std::wstring vs_utf8_to_wide(const char *utf8) {
    if (!utf8 || utf8[0] == '\0') return std::wstring();
    int len = MultiByteToWideChar(CP_UTF8, 0, utf8, -1, nullptr, 0);
    if (len <= 1) return std::wstring();
    std::wstring out(static_cast<size_t>(len), L'\0');
    MultiByteToWideChar(CP_UTF8, 0, utf8, -1, out.data(), len);
    out.resize(static_cast<size_t>(len - 1));
    return out;
}

std::string vs_wide_to_utf8(const wchar_t *wide) {
    if (!wide || wide[0] == L'\0') return std::string();
    int len = WideCharToMultiByte(CP_UTF8, 0, wide, -1, nullptr, 0, nullptr, nullptr);
    if (len <= 1) return std::string();
    std::string out(static_cast<size_t>(len), '\0');
    WideCharToMultiByte(CP_UTF8, 0, wide, -1, out.data(), len, nullptr, nullptr);
    out.resize(static_cast<size_t>(len - 1));
    return out;
}

void vs_copy_utf8(const std::string &src, char *dst, size_t dstLen) {
    if (!dst || dstLen == 0) return;
    size_t n = std::min(src.size(), dstLen - 1);
    memcpy(dst, src.data(), n);
    dst[n] = '\0';
}

// =========================================================================
// C Bridge Implementations (Windows)
// =========================================================================

extern "C" {

bool vs_capture_start(const VsStartConfig *cfg, char *err_buf, size_t err_buf_len) {
    if (!cfg) return false;
    std::string err;
    bool ok = win_engine().start(*cfg, err);
    if (!ok && err_buf && err_buf_len > 0) {
        vs_copy_utf8(err, err_buf, err_buf_len);
    }
    return ok;
}

void vs_capture_set_paused(bool paused) {
    win_engine().set_paused(paused);
}

void vs_capture_stop(void) {
    win_engine().stop_recording();
}

void vs_mic_monitor_set_enabled(bool enabled, const char *device_id) {
    win_mic_monitor().set_enabled(enabled, device_id ? std::string(device_id) : std::string());
}

void vs_ui_refresh_sources_async(void) {
    std::thread([]() {
        ScopedComInit com(COINIT_MULTITHREADED);

        // 1. Discover microphones via WASAPI
        std::vector<VsMicItem> mics;
        VsMicItem defMic{};
        vs_copy_utf8("", defMic.device_id, sizeof(defMic.device_id));
        vs_copy_utf8("System Default Microphone", defMic.name, sizeof(defMic.name));
        mics.push_back(defMic);

        ComPtr<IMMDeviceEnumerator> enumerator;
        if (SUCCEEDED(CoCreateInstance(
                __uuidof(MMDeviceEnumerator), nullptr, CLSCTX_ALL, IID_PPV_ARGS(&enumerator)))) {
            ComPtr<IMMDeviceCollection> col;
            if (SUCCEEDED(enumerator->EnumAudioEndpoints(eCapture, DEVICE_STATE_ACTIVE, &col)) && col) {
                UINT count = 0;
                col->GetCount(&count);
                for (UINT i = 0; i < count; ++i) {
                    ComPtr<IMMDevice> dev;
                    if (FAILED(col->Item(i, &dev)) || !dev) continue;
                    LPWSTR rawId = nullptr;
                    if (FAILED(dev->GetId(&rawId)) || !rawId) continue;
                    std::string idUtf8 = vs_wide_to_utf8(rawId);
                    CoTaskMemFree(rawId);

                    std::string nameUtf8 = "Microphone";
                    ComPtr<IPropertyStore> props;
                    if (SUCCEEDED(dev->OpenPropertyStore(STGM_READ, &props)) && props) {
                        PROPVARIANT pv;
                        PropVariantInit(&pv);
                        if (SUCCEEDED(props->GetValue(PKEY_Device_FriendlyName, &pv)) &&
                            pv.vt == VT_LPWSTR && pv.pwszVal) {
                            nameUtf8 = vs_wide_to_utf8(pv.pwszVal);
                        }
                        PropVariantClear(&pv);
                    }

                    VsMicItem item{};
                    vs_copy_utf8(idUtf8, item.device_id, sizeof(item.device_id));
                    vs_copy_utf8(nameUtf8, item.name, sizeof(item.name));
                    mics.push_back(item);
                }
            }
        }

        vs_rust_set_mics(mics.data(), static_cast<uint32_t>(mics.size()));
        vs_win_ui_set_mics(mics.data(), static_cast<uint32_t>(mics.size()));

        // 2. Discover monitors and windows
        std::vector<VsSourceItem> sources;
        auto monitors = enumerate_monitors();
        for (size_t i = 0; i < monitors.size(); ++i) {
            const auto &m = monitors[i];
            int w = m.rect.right - m.rect.left;
            int h = m.rect.bottom - m.rect.top;
            VsSourceItem item{};
            item.kind = VS_SOURCE_DISPLAY;
            item.source_id = static_cast<uint32_t>(i + 1);
            item.width = static_cast<uint32_t>(std::max(1, w));
            item.height = static_cast<uint32_t>(std::max(1, h));
            char title[128];
            snprintf(
                title, sizeof(title),
                m.isPrimary ? "Display %zu (Primary)" : "Display %zu",
                i + 1
            );
            vs_copy_utf8(title, item.title, sizeof(item.title));
            char sub[64];
            snprintf(sub, sizeof(sub), "%d x %d", w, h);
            vs_copy_utf8(sub, item.subtitle, sizeof(item.subtitle));
            sources.push_back(item);
        }

        WindowEnumCtx wctx{GetCurrentProcessId(), &sources};
        EnumWindows(enum_windows_proc, reinterpret_cast<LPARAM>(&wctx));

        vs_rust_set_sources(sources.data(), static_cast<uint32_t>(sources.size()));
        vs_win_ui_set_sources(sources.data(), static_cast<uint32_t>(sources.size()));
    }).detach();
}

bool vs_check_screen_permission(bool /*prompt*/) {
    return true;
}

int vs_check_mic_permission(bool /*prompt*/) {
    return VS_MIC_PERM_AUTHORIZED;
}

void vs_open_path_in_finder(const char *path) {
    if (!path || path[0] == '\0') return;
    std::wstring args = L"/select,\"" + vs_utf8_to_wide(path) + L"\"";
    ShellExecuteW(nullptr, L"open", L"explorer.exe", args.c_str(), nullptr, SW_SHOWNORMAL);
}

void vs_open_folder_in_finder(const char *dir_path) {
    if (!dir_path || dir_path[0] == '\0') return;
    std::wstring wdir = vs_utf8_to_wide(dir_path);
    ShellExecuteW(nullptr, L"open", wdir.c_str(), nullptr, nullptr, SW_SHOWNORMAL);
}

void vs_open_privacy_settings(int kind) {
    const wchar_t *uri = L"ms-settings:display";
    if (kind == 1) {
        uri = L"ms-settings:privacy-microphone";
    } else if (kind == 2) {
        uri = L"ms-settings:privacy-speech";
    }
    ShellExecuteW(nullptr, L"open", uri, nullptr, nullptr, SW_SHOWNORMAL);
}

void vs_choose_output_folder(const char *initial_dir) {
    std::string initCopy = initial_dir ? std::string(initial_dir) : std::string();
    std::thread([initCopy]() {
        ScopedComInit com(COINIT_APARTMENTTHREADED);
        ComPtr<IFileOpenDialog> dlg;
        if (FAILED(CoCreateInstance(CLSID_FileOpenDialog, nullptr, CLSCTX_ALL, IID_PPV_ARGS(&dlg))) || !dlg) {
            return;
        }
        DWORD opts = 0;
        dlg->GetOptions(&opts);
        dlg->SetOptions(opts | FOS_PICKFOLDERS | FOS_FORCEFILESYSTEM | FOS_PATHMUSTEXIST);
        dlg->SetTitle(L"Choose Recordings Folder");

        if (!initCopy.empty()) {
            std::wstring winit = vs_utf8_to_wide(initCopy.c_str());
            ComPtr<IShellItem> folderItem;
            if (SUCCEEDED(SHCreateItemFromParsingName(winit.c_str(), nullptr, IID_PPV_ARGS(&folderItem)))) {
                dlg->SetFolder(folderItem.Get());
            }
        }

        HWND owner = vs_win_get_main_hwnd();
        if (SUCCEEDED(dlg->Show(owner))) {
            ComPtr<IShellItem> result;
            if (SUCCEEDED(dlg->GetResult(&result)) && result) {
                PWSTR pszPath = nullptr;
                if (SUCCEEDED(result->GetDisplayName(SIGDN_FILESYSPATH, &pszPath)) && pszPath) {
                    std::string chosen = vs_wide_to_utf8(pszPath);
                    CoTaskMemFree(pszPath);
                    vs_rust_action_set_output_dir(chosen.c_str());
                }
            }
        }
    }).detach();
}

} // extern "C"
