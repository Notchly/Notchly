import Foundation
import Metal

/// Run with scripts/Translator/smoke.zsh, outside of the application process.
@main
struct TranslationSmoke {
    static func main() async {
        do {
            try await run()
        } catch {
            print("Smoke test failed (\(error)). Check the model, framework and Metal availability.")
            exit(1)
        }
    }

    static func run() async throws {
        guard LlamaEngine.isAvailable, (2...3).contains(CommandLine.arguments.count) else {
            throw TranslationFailure.engine
        }
        let engine = LlamaEngine()
        let url = URL(fileURLWithPath: CommandLine.arguments[1])
        func request(_ from: String, _ to: String, _ text: String, explicit: Bool = true) -> TranslationRequest {
            TranslationRequest(id: UUID(), text: text, source: from, target: to, explicitSource: explicit, modelURL: url)
        }

        if CommandLine.arguments.count == 3 {
            switch CommandLine.arguments[2] {
            case "--benchmark":
                try await benchmark(engine, url: url)
            case "--quality":
                var failures = 0
                for (i, item) in Fixtures.cases(benchmark: false).enumerated() {
                    let label = "\(i + 1). \(item.from) → \(item.to)"
                    do {
                        let result = try await engine.translate(request(item.from, item.to, item.text)) {}
                        print("\(label) \(result.debugDescription)")
                        for literal in ["<source>", "</source>", "<｜hy_Assistant｜>", "14:30", "15:45",
                                        "25", "72", "test@example.com", "${BUILD_ID}"] {
                            if result.contains(literal) != item.text.contains(literal) {
                                print("Unexpected change to \(literal)")
                                failures += 1
                            }
                        }
                    } catch {
                        print("\(label) failed (\(error))")
                        failures += 1
                    }
                }
                await engine.unload()
                guard failures == 0 else { throw TranslationFailure.incomplete }
            default:
                print("Expected --benchmark or --quality.")
                exit(2)
            }
            return
        }

        let examples = [
            request("en", "ru", "The build failed after the update.", explicit: false),
            request("ru", "en", "Сборка завершилась с ошибкой после обновления."),
            request("en", "de", "The meeting starts tomorrow at 14:30."),
            request("de", "en", "Das Treffen beginnt morgen um 14:30 Uhr.", explicit: false),
            request("de", "ru", "Bitte senden Sie mir den Bericht bis Freitag."),
            request("ru", "de", "Пожалуйста, пришлите мне отчёт до пятницы.")
        ]
        for example in examples {
            let start = ContinuousClock.now
            let result = try await engine.translate(example) {}
            print("\(example.source) → \(example.target) (\(start.duration(to: .now))) \(result)")
            guard result != example.text, !result.contains("<source>"), !result.contains("</source>") else {
                throw TranslationFailure.engine
            }
        }

        for text in [String(repeating: "a", count: 4001), String(repeating: "🙂", count: 3500)] {
            do {
                _ = try await engine.translate(request("en", "de", text)) {}
                throw TranslationFailure.engine
            } catch TranslationFailure.inputTooLong {
                print("Rejected over-limit input")
            }
        }

        let long = request("en", "ru", String(repeating: "Please review the changes. ", count: 100))
        do {
            _ = try await engine.translate(long) { Task { await engine.cancel(long.id) } }
            throw TranslationFailure.engine
        } catch is CancellationError {
            print("Cancelled during generation")
        }
        await engine.unload()
        let result = try await engine.translate(examples[1]) {}
        print("Reloaded after unload (ru → en) \(result)")
        await engine.unload()
    }

    private static func benchmark(_ engine: LlamaEngine, url: URL) async throws {
        guard let device = MTLCreateSystemDefaultDevice() else { throw TranslationFailure.engine }
        let fixtures = Fixtures.cases(benchmark: true)
        print("Standalone engine only on \(device.name), \(ProcessInfo.processInfo.physicalMemory >> 30) GiB")
        var maxFootprint = try footprint()
        var maxMetal = device.currentAllocatedSize
        print("Baseline bytes, footprint \(maxFootprint), Metal \(maxMetal)")
        let sampleMemory = Task { @MainActor in
            while !Task.isCancelled {
                maxFootprint = max(maxFootprint, try footprint())
                maxMetal = max(maxMetal, device.currentAllocatedSize)
                try? await Task.sleep(for: .milliseconds(20))
            }
        }
        defer { sampleMemory.cancel() }
        for cold in [true, false] {
            var elapsed = [Double]()
            for index in 0..<(cold ? 20 : 40) {
                if cold { await engine.unload() }
                let item = fixtures[index % fixtures.count]
                let request = TranslationRequest(id: UUID(), text: item.text, source: item.from,
                    target: item.to, explicitSource: true, modelURL: url)
                let start = ContinuousClock.now
                _ = try await engine.translate(request) {}
                let duration = start.duration(to: .now).components
                elapsed.append(Double(duration.seconds) + Double(duration.attoseconds) / 1e18)
            }
            elapsed.sort()
            let mid = elapsed.count / 2
            let median = (elapsed[mid - 1] + elapsed[mid]) * 0.5
            let p95 = elapsed[Int(ceil(Double(elapsed.count) * 0.95)) - 1]
            print("\(cold ? "Unloaded" : "Resident") \(elapsed.count) samples, median \(median)s, p95 \(p95)s")
        }
        sampleMemory.cancel()
        try await sampleMemory.value
        print("Sampled peak bytes, footprint \(maxFootprint), Metal \(maxMetal)")
        // Simulate the app's 60 s unload timer here. The app coordinator is tested separately.
        try await Task.sleep(for: .seconds(60))
        await engine.unload()
        try await Task.sleep(for: .seconds(30))
        print("At 90 s idle, footprint \(try footprint()), Metal \(device.currentAllocatedSize)")
    }

    private static func footprint() throws -> UInt64 {
        var info = task_vm_info_data_t()
        var count = mach_msg_type_number_t(MemoryLayout.size(ofValue: info) / MemoryLayout<integer_t>.size)
        let capacity = Int(count)
        let status = withUnsafeMutablePointer(to: &info) {
            $0.withMemoryRebound(to: integer_t.self, capacity: capacity) {
                task_info(mach_task_self_, task_flavor_t(TASK_VM_INFO), $0, &count)
            }
        }
        guard status == KERN_SUCCESS else { throw TranslationFailure.engine }
        return info.phys_footprint
    }
}
