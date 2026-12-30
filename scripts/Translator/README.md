# Local translation engine checks

Use a native Apple Silicon Mac with Metal, Xcode, and the dependencies already resolved by the Notchly project. This script uses the same engine as the app and runs only synthetic cases. It downloads nothing, checks the model size and SHA-256, compiles into a temporary directory, and leaves the original model and app settings alone.

Set `model` to an existing verified file and `slice` to the directory containing `llama.framework` inside the [pinned XCFramework](../../Vendor/NotchlyLlama/Package.swift). The SwiftPM artifact is usually in DerivedData under `SourcePackages/artifacts`.

```zsh
model="/path/to/Hy-MT3-1.8B-Q4_K_M.gguf"
slice="/path/to/llama.xcframework/macos-arm64_x86_64"

scripts/Translator/smoke.zsh "$model" "$slice"
scripts/Translator/smoke.zsh "$model" "$slice" --quality
scripts/Translator/smoke.zsh "$model" "$slice" --benchmark
scripts/Translator/integration.zsh "$model" "$slice"
```

- The default check covers six language directions, character and token limits, cancellation during generation, unloading, and reloading.
- `--quality` translates ten synthetic cases per direction and checks selected identifiers, numbers and delimiters. Review the printed translations against [Fixtures.swift](Fixtures.swift) for meaning, negations, grammar and formatting. Sampling can produce different wordings.
- `--benchmark` uses twenty 60–120 character examples. It unloads the model before each of the first twenty trials, then runs the set twice with resident weights. The test samples physical footprint and Metal allocations separately every 20 ms. It simulates the coordinator's 60-second idle timeout and reads memory again at 90 seconds. Allow about two minutes.
- `integration.zsh` checks the store, manager and service provider across two processes with an isolated temporary installation and private pasteboards. It exercises the explicit clipboard command, a simulated double ⌘C, English, German and Russian single words, and automatic switching between English and each other catalog language. It feeds each translated sentence back through detection and checks the output language, year and unchanged clipboard. This requires space for a second copy of the model. The checks cover routing and basic output properties. Bilingual review is still needed for translation quality and language pairs outside the test set.

## Prototype run

Measured from the working tree based on `6f872fe`, compiled with `swiftc -O` using Xcode 27.3 (27C47) on macOS 27.2.1 (26B131), Apple M4 Max with 36 GiB memory and AC power. The model was [Tencent Hy-MT3 1.8B Q4_K_M](https://huggingface.co/tencent/Hy-MT3-1.8B-GGUF/tree/02969629feae5b30a9c084179517a5de188f8862). The binary was [llama.cpp b13839](https://github.com/ggml-org/llama.cpp/releases/tag/b13839).

The engine checks the [Tencent template](https://huggingface.co/tencent/Hy-MT3-1.8B/blob/main/chat_template.jinja) boundary tokens against the installed vocabulary. A single user message uses BOS 120000, user 120006, literal text with special parsing disabled, then assistant 120007. The end marker 120020 is an end-of-generation token. The engine used temperature 0.7, top-p 0.6, top-k 20, repetition penalty 1.05, a 4,096-token context and GPU offload.

| Direction | Sample result |
| --- | --- |
| EN → RU | Сборка не удалась после обновления. |
| RU → EN | The build completed with an error after the update. |
| EN → DE | Die Besprechung beginnt morgen um 14:30 Uhr. |
| DE → EN | The meeting begins tomorrow at 14:30. |
| DE → RU | Пожалуйста, отправьте мне отчёт до пятницы. |
| RU → DE | Bitte senden Sie mir den Bericht bis Freitag. |

All 60 synthetic cases passed the literal checks after protecting user-supplied delimiters and removing echoed prompt boundaries. Manual inspection still found grammar errors, inconsistent word choices and merged lines. Bilingual scoring is pending.

| Model at request start | Trials | Median | p95 |
| --- | ---: | ---: | ---: |
| Unloaded | 20 | 314 ms | 374 ms |
| Resident | 40 | 206 ms | 262 ms |

| Measurement in bytes | Baseline | Sampled peak | After 90 s idle |
| --- | ---: | ---: | ---: |
| Process physical footprint | 4,997,792 | 525,371,432 | 78,971,816 |
| Metal allocations | 81,920 | 1,738,850,304 | 737,280 |

The timings cover the standalone engine, from the call to `translate` through the returned string. Verification ran before measurement and warmed the filesystem cache. The test did not change system networking, power mode or other running applications. Metal and process figures overlap on unified memory and must be considered separately.

Before release, measure the complete signed app on the target M1 / 8 GiB machine and supported OS versions with the network disconnected. Include time to first UI response, end-to-end translation, cancellation visibility, repeated allocation checks in Instruments, DMG size, and comparison with independently generated reference translations.

## Local packaging comparison

Using the same arm64 Release build settings and an unsigned HFS+ UDZO test image containing only the app, the baseline at `6f872fe` measured 3,189,253 bytes. The local prototype measured 15,828,257 bytes, an increase of 12,639,004 bytes. These measurements exclude the 1,348,432,160-byte GGUF and production distribution assets. A separate ad hoc Release archive contained both arm64 and x86_64, the engine framework, both license texts and the Services declaration. It passed `codesign --verify --deep --strict`. Production signing and notarization remain release checks.
