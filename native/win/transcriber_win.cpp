#include "voxscreen_win_internal.h"

#include <windows.h>
#include <mfapi.h>
#include <mfidl.h>
#include <mfreadwrite.h>
#include <mmreg.h>
#include <sapi.h>
#include <wrl/client.h>

#include <atomic>
#include <cstdint>
#include <cstdio>
#include <cstring>
#include <string>
#include <thread>
#include <vector>

using Microsoft::WRL::ComPtr;

namespace {

std::atomic<bool> g_transcribeBusy{false};

struct WavHeader {
    char riff[4];
    uint32_t chunkSize;
    char wave[4];
    char fmt[4];
    uint32_t subchunk1Size;
    uint16_t audioFormat;
    uint16_t numChannels;
    uint32_t sampleRate;
    uint32_t byteRate;
    uint16_t blockAlign;
    uint16_t bitsPerSample;
    char data[4];
    uint32_t dataSize;
};

// Decode first audio track of MP4/MOV to a 16 kHz 16-bit mono WAV file for SAPI 5.
bool decode_media_to_wav_16k_mono(const std::wstring &mediaPath, const std::wstring &wavPath, std::string &errOut) {
    HRESULT hr = MFStartup(MF_VERSION);
    if (FAILED(hr)) {
        errOut = "Failed to initialize Media Foundation for transcription.";
        return false;
    }

    bool ok = false;
    {
        ComPtr<IMFSourceReader> reader;
        hr = MFCreateSourceReaderFromURL(mediaPath.c_str(), nullptr, &reader);
        if (FAILED(hr) || !reader) {
            errOut = "Could not open recording file for transcription.";
            MFShutdown();
            return false;
        }

        reader->SetStreamSelection(static_cast<DWORD>(MF_SOURCE_READER_ALL_STREAMS), FALSE);
        hr = reader->SetStreamSelection(static_cast<DWORD>(MF_SOURCE_READER_FIRST_AUDIO_STREAM), TRUE);
        if (FAILED(hr)) {
            errOut = "Recording contains no audio track to transcribe.";
            MFShutdown();
            return false;
        }

        ComPtr<IMFMediaType> pcmType;
        MFCreateMediaType(&pcmType);
        pcmType->SetGUID(MF_MT_MAJOR_TYPE, MFMediaType_Audio);
        pcmType->SetGUID(MF_MT_SUBTYPE, MFAudioFormat_PCM);
        pcmType->SetUINT32(MF_MT_AUDIO_NUM_CHANNELS, 1);
        pcmType->SetUINT32(MF_MT_AUDIO_SAMPLES_PER_SECOND, 16000);
        pcmType->SetUINT32(MF_MT_AUDIO_BITS_PER_SAMPLE, 16);
        pcmType->SetUINT32(MF_MT_AUDIO_BLOCK_ALIGNMENT, 2);
        pcmType->SetUINT32(MF_MT_AUDIO_AVG_BYTES_PER_SECOND, 32000);

        hr = reader->SetCurrentMediaType(
            static_cast<DWORD>(MF_SOURCE_READER_FIRST_AUDIO_STREAM), nullptr, pcmType.Get()
        );
        if (FAILED(hr)) {
            errOut = "Could not configure audio decoder for transcription.";
            MFShutdown();
            return false;
        }

        HANDLE hFile = CreateFileW(
            wavPath.c_str(),
            GENERIC_WRITE,
            0,
            nullptr,
            CREATE_ALWAYS,
            FILE_ATTRIBUTE_TEMPORARY,
            nullptr
        );
        if (hFile == INVALID_HANDLE_VALUE) {
            errOut = "Could not create temporary audio file for transcription.";
            MFShutdown();
            return false;
        }

        WavHeader hdr{};
        memcpy(hdr.riff, "RIFF", 4);
        memcpy(hdr.wave, "WAVE", 4);
        memcpy(hdr.fmt, "fmt ", 4);
        hdr.subchunk1Size = 16;
        hdr.audioFormat = 1; // PCM
        hdr.numChannels = 1;
        hdr.sampleRate = 16000;
        hdr.bitsPerSample = 16;
        hdr.blockAlign = 2;
        hdr.byteRate = 32000;
        memcpy(hdr.data, "data", 4);

        DWORD written = 0;
        WriteFile(hFile, &hdr, sizeof(hdr), &written, nullptr);

        uint32_t totalBytes = 0;
        for (;;) {
            DWORD streamFlags = 0;
            ComPtr<IMFSample> sample;
            hr = reader->ReadSample(
                static_cast<DWORD>(MF_SOURCE_READER_FIRST_AUDIO_STREAM),
                0,
                nullptr,
                &streamFlags,
                nullptr,
                &sample
            );
            if (FAILED(hr) || (streamFlags & MF_SOURCE_READERF_ENDOFSTREAM) != 0) {
                break;
            }
            if (!sample) continue;

            ComPtr<IMFMediaBuffer> buffer;
            if (SUCCEEDED(sample->ConvertToContiguousBuffer(&buffer)) && buffer) {
                BYTE *data = nullptr;
                DWORD curLen = 0;
                if (SUCCEEDED(buffer->Lock(&data, nullptr, &curLen)) && data && curLen > 0) {
                    DWORD chunkWritten = 0;
                    WriteFile(hFile, data, curLen, &chunkWritten, nullptr);
                    totalBytes += chunkWritten;
                    buffer->Unlock();
                }
            }
        }

        hdr.dataSize = totalBytes;
        hdr.chunkSize = 36 + totalBytes;
        SetFilePointer(hFile, 0, nullptr, FILE_BEGIN);
        WriteFile(hFile, &hdr, sizeof(hdr), &written, nullptr);
        CloseHandle(hFile);

        ok = (totalBytes > 0);
        if (!ok) {
            errOut = "No audio samples found in recording.";
        }
    }

    MFShutdown();
    return ok;
}

void run_windows_transcription(std::string mediaPath) {
    struct BusyReset {
        ~BusyReset() { g_transcribeBusy.store(false); }
    } resetGuard;

    HRESULT comHr = CoInitializeEx(nullptr, COINIT_MULTITHREADED);
    struct ComReset {
        bool active;
        ~ComReset() {
            if (active) CoUninitialize();
        }
    } comGuard{SUCCEEDED(comHr)};

    std::wstring wideMedia = vs_utf8_to_wide(mediaPath.c_str());
    if (GetFileAttributesW(wideMedia.c_str()) == INVALID_FILE_ATTRIBUTES) {
        vs_rust_on_transcription_finished(false, mediaPath.c_str(), "", nullptr, 0, "Recording file not found on disk.");
        return;
    }

    wchar_t tempDir[MAX_PATH]{};
    wchar_t tempWav[MAX_PATH]{};
    GetTempPathW(MAX_PATH, tempDir);
    GetTempFileNameW(tempDir, L"vsx", 0, tempWav);
    std::wstring wavPath = std::wstring(tempWav) + L".wav";
    DeleteFileW(tempWav);

    struct TempCleanup {
        std::wstring path;
        ~TempCleanup() {
            if (!path.empty()) DeleteFileW(path.c_str());
        }
    } tempCleanup{wavPath};

    std::string decodeErr;
    if (!decode_media_to_wav_16k_mono(wideMedia, wavPath, decodeErr)) {
        vs_rust_on_transcription_finished(false, mediaPath.c_str(), "", nullptr, 0, decodeErr.c_str());
        return;
    }

    ComPtr<ISpRecognizer> recognizer;
    HRESULT hr = CoCreateInstance(CLSID_SpInprocRecognizer, nullptr, CLSCTX_INPROC_SERVER, IID_PPV_ARGS(&recognizer));
    if (FAILED(hr) || !recognizer) {
        vs_rust_on_transcription_finished(
            false,
            mediaPath.c_str(),
            "",
            nullptr,
            0,
            "Windows Speech Recognition (SAPI) is unavailable. Enable Speech in Windows Settings."
        );
        return;
    }

    ComPtr<ISpStream> spStream;
    hr = CoCreateInstance(CLSID_SpStream, nullptr, CLSCTX_ALL, IID_PPV_ARGS(&spStream));
    if (FAILED(hr) || !spStream) {
        vs_rust_on_transcription_finished(false, mediaPath.c_str(), "", nullptr, 0, "Failed to initialize SAPI audio stream.");
        return;
    }

    WAVEFORMATEX wfx{};
    wfx.wFormatTag = WAVE_FORMAT_PCM;
    wfx.nChannels = 1;
    wfx.nSamplesPerSec = 16000;
    wfx.wBitsPerSample = 16;
    wfx.nBlockAlign = 2;
    wfx.nAvgBytesPerSec = 32000;

    hr = spStream->BindToFile(wavPath.c_str(), SPFM_OPEN_READONLY, &SPDFID_WaveFormatEx, &wfx, 0);
    if (FAILED(hr)) {
        vs_rust_on_transcription_finished(false, mediaPath.c_str(), "", nullptr, 0, "Failed to bind audio stream for transcription.");
        return;
    }

    hr = recognizer->SetInput(spStream.Get(), TRUE);
    if (FAILED(hr)) {
        vs_rust_on_transcription_finished(false, mediaPath.c_str(), "", nullptr, 0, "Failed to configure speech recognizer input.");
        return;
    }

    ComPtr<ISpRecoContext> recoCtx;
    hr = recognizer->CreateRecoContext(&recoCtx);
    if (FAILED(hr) || !recoCtx) {
        vs_rust_on_transcription_finished(false, mediaPath.c_str(), "", nullptr, 0, "Failed to create speech recognition context.");
        return;
    }

    const ULONGLONG interest = SPFEI(SPEI_RECOGNITION) | SPFEI(SPEI_END_SR_STREAM);
    recoCtx->SetInterest(interest, interest);
    recoCtx->SetNotifyWin32Event();

    ComPtr<ISpRecoGrammar> grammar;
    hr = recoCtx->CreateGrammar(1, &grammar);
    if (FAILED(hr) || !grammar) {
        vs_rust_on_transcription_finished(false, mediaPath.c_str(), "", nullptr, 0, "Failed to create dictation grammar.");
        return;
    }

    hr = grammar->LoadDictation(nullptr, SPLO_STATIC);
    if (FAILED(hr)) {
        vs_rust_on_transcription_finished(
            false,
            mediaPath.c_str(),
            "",
            nullptr,
            0,
            "No offline Windows Speech language pack installed (install via Windows Settings -> Speech)."
        );
        return;
    }

    hr = grammar->SetDictationState(SPRS_ACTIVE);
    if (FAILED(hr)) {
        vs_rust_on_transcription_finished(false, mediaPath.c_str(), "", nullptr, 0, "Failed to start dictation recognition.");
        return;
    }

    std::string fullText;
    std::vector<VsTranscriptSegment> segments;
    bool streamEnded = false;

    while (!streamEnded) {
        HRESULT waitHr = recoCtx->WaitForNotifyEvent(15000);
        if (waitHr == S_FALSE) {
            break; // Timeout
        }
        SPEVENT ev{};
        ULONG fetched = 0;
        while (recoCtx->GetEvents(1, &ev, &fetched) == S_OK && fetched > 0) {
            if (ev.eEventId == SPEI_RECOGNITION && ev.elParamType == SPET_LPARAM_IS_OBJECT && ev.lParam != 0) {
                auto *recoResult = reinterpret_cast<ISpRecoResult *>(ev.lParam);
                LPWSTR phraseText = nullptr;
                if (SUCCEEDED(recoResult->GetText(SP_GETWHOLEPHRASE, SP_GETWHOLEPHRASE, TRUE, &phraseText, nullptr)) &&
                    phraseText) {
                    std::string chunk = vs_wide_to_utf8(phraseText);
                    CoTaskMemFree(phraseText);
                    if (!chunk.empty()) {
                        if (!fullText.empty()) {
                            fullText.push_back(' ');
                        }
                        fullText += chunk;
                    }
                }

                SPPHRASE *phrase = nullptr;
                if (SUCCEEDED(recoResult->GetPhrase(&phrase)) && phrase) {
                    for (ULONG i = 0; i < phrase->Rule.ulCountOfElements; ++i) {
                        const SPPHRASEELEMENT &el = phrase->pElements[i];
                        if (!el.pszDisplayText || el.pszDisplayText[0] == L'\0') continue;
                        VsTranscriptSegment seg{};
                        seg.start_sec = static_cast<double>(el.ulAudioTimeOffset) / 10000000.0;
                        seg.duration_sec = static_cast<double>(el.ulAudioSizeTime) / 10000000.0;
                        vs_copy_utf8(vs_wide_to_utf8(el.pszDisplayText), seg.text, sizeof(seg.text));
                        segments.push_back(seg);
                    }
                    CoTaskMemFree(phrase);
                }
                recoResult->Release();
            } else if (ev.eEventId == SPEI_END_SR_STREAM) {
                streamEnded = true;
            } else if (ev.elParamType == SPET_LPARAM_IS_OBJECT && ev.lParam != 0) {
                reinterpret_cast<IUnknown *>(ev.lParam)->Release();
            } else if (ev.elParamType == SPET_LPARAM_IS_POINTER && ev.lParam != 0) {
                CoTaskMemFree(reinterpret_cast<void *>(ev.lParam));
            }
        }
    }

    grammar->SetDictationState(SPRS_INACTIVE);
    spStream->Close();

    vs_rust_on_transcription_finished(
        true,
        mediaPath.c_str(),
        fullText.c_str(),
        segments.empty() ? nullptr : segments.data(),
        static_cast<uint32_t>(segments.size()),
        ""
    );
}

} // namespace

extern "C" {

void vs_transcribe_recording(const char *media_path) {
    if (!media_path || media_path[0] == '\0') {
        vs_rust_on_transcription_finished(false, "", "", nullptr, 0, "No recording path provided.");
        return;
    }
    bool expected = false;
    if (!g_transcribeBusy.compare_exchange_strong(expected, true)) {
        vs_rust_on_transcription_finished(
            false, media_path, "", nullptr, 0, "A transcription is already in progress."
        );
        return;
    }
    std::string pathCopy(media_path);
    std::thread(run_windows_transcription, std::move(pathCopy)).detach();
}

int vs_check_speech_permission(bool /*prompt*/) {
    return VS_SPEECH_PERM_AUTHORIZED;
}

} // extern "C"
