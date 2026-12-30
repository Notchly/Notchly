import Foundation

#if arch(arm64)
import Metal
import llama
#endif

/// Keep request cancellation responsive while the worker is in a synchronous native call.
actor LlamaEngine: TranslationEngine {
    #if arch(arm64)
    nonisolated static let isAvailable = true
    private let worker = LlamaWorker()
    private var active: (id: UUID, task: Task<String, Error>)?

    func translate(
        _ request: TranslationRequest,
        onGenerating: @escaping @Sendable () -> Void
    ) async throws -> String {
        try Task.checkCancellation()
        active?.task.cancel()
        let task = Task { try await worker.generate(request, onGenerating: onGenerating) }
        active = (request.id, task)
        defer { if active?.id == request.id { active = nil } }
        return try await withTaskCancellationHandler {
            try await task.value
        } onCancel: {
            task.cancel()
        }
    }

    func cancel(_ id: UUID) {
        if active?.id == id { active?.task.cancel() }
    }

    func unload() async {
        active?.task.cancel()
        await worker.unload()
    }
    #else
    nonisolated static let isAvailable = false
    func translate(
        _ request: TranslationRequest,
        onGenerating: @escaping @Sendable () -> Void
    ) async throws -> String { throw TranslationFailure.engine }
    func cancel(_ id: UUID) {}
    func unload() {}
    #endif
}

#if arch(arm64)
/// Native calls never suspend. Unload must wait for the worker to finish releasing its context.
private actor LlamaWorker {
    private nonisolated let queue = DispatchSerialQueue(label: "xyz.notchly.translation", qos: .userInitiated)
    nonisolated var unownedExecutor: UnownedSerialExecutor { queue.asUnownedSerialExecutor() }

    private var model: LlamaModel?

    func unload() { model = nil }

    func generate(_ request: TranslationRequest, onGenerating: @Sendable () -> Void) throws -> String {
        try Task.checkCancellation()
        let prompt = try HyMT3(request)
        do {
            if model?.url != request.modelURL {
                unload()
                model = try LlamaModel(url: request.modelURL)
            }
            guard let model else { throw TranslationFailure.engine }
            try Task.checkCancellation()
            let result = try model.translate(prompt.message, onGenerating: onGenerating)
            return try prompt.translation(result)
        } catch TranslationFailure.engine {
            unload()
            throw TranslationFailure.engine
        }
    }
}

private nonisolated final class LlamaModel {
    let url: URL
    private let model: OpaquePointer
    private let vocab: OpaquePointer

    // Both log sinks are process-wide. Set them before the first backend or model call.
    private static let backend: Void = {
        llama_log_set({ _, _, _ in }, nil)
        ggml_log_set({ _, _, _ in }, nil)
        llama_backend_init()
    }()

    init(url: URL) throws {
        self.url = url
        guard url.isFileURL, MTLCreateSystemDefaultDevice() != nil else { throw TranslationFailure.engine }
        _ = Self.backend
        guard llama_supports_gpu_offload() else { throw TranslationFailure.engine }
        var parameters = llama_model_default_params()
        parameters.n_gpu_layers = -1
        parameters.load_mode = LLAMA_LOAD_MODE_MMAP
        parameters.progress_callback = { _, _ in !Task.isCancelled }
        guard let loaded = llama_model_load_from_file(url.path, parameters) else {
            try Task.checkCancellation()
            throw TranslationFailure.engine
        }
        guard let vocabulary = llama_model_get_vocab(loaded), HyMT3.matches(vocabulary) else {
            llama_model_free(loaded)
            throw TranslationFailure.engine
        }
        model = loaded
        vocab = vocabulary
    }

    deinit { llama_model_free(model) }

    func translate(_ message: String, onGenerating: @Sendable () -> Void) throws -> String {
        let prompt = try HyMT3.tokens(message, vocab: vocab)
        try Task.checkCancellation()
        var params = llama_context_default_params()
        params.n_ctx = 4096
        params.n_batch = 256
        params.n_ubatch = 256
        params.abort_callback = { _ in Task.isCancelled }
        guard let context = llama_init_from_model(model, params) else { throw TranslationFailure.engine }
        defer { llama_free(context) }
        guard let batch = llama_batch_ext_init(context) else { throw TranslationFailure.engine }
        defer { llama_batch_ext_free(batch) }
        guard let sampler = llama_sampler_chain_init(llama_sampler_chain_default_params()) else {
            throw TranslationFailure.engine
        }
        defer { llama_sampler_free(sampler) }
        func add(_ stage: UnsafeMutablePointer<llama_sampler>?) throws {
            guard let stage else { throw TranslationFailure.engine }
            llama_sampler_chain_add(sampler, stage)
        }
        try add(llama_sampler_init_penalties(llama_vocab_n_tokens(vocab), 64, 1.05, 0, 0))
        try add(llama_sampler_init_top_k(20))
        try add(llama_sampler_init_top_p(0.6, 1))
        try add(llama_sampler_init_temp(0.7))
        try add(llama_sampler_init_dist(LLAMA_DEFAULT_SEED))

        var position: llama_pos = 0
        func decode(_ tokens: ArraySlice<llama_token>) throws {
            try Task.checkCancellation()
            llama_batch_ext_clear(batch)
            for token in tokens {
                let index = llama_batch_ext_add_token(batch, 0, token)
                guard index >= 0, llama_batch_ext_set_pos(batch, index, &position) else {
                    throw TranslationFailure.engine
                }
                position += 1
            }
            guard llama_batch_ext_set_output_logits(batch, Int32(tokens.count - 1), true) else {
                throw TranslationFailure.engine
            }
            let result = llama_process(context, LLAMA_PROCESS_TYPE_DECODE, batch)
            try Task.checkCancellation()
            guard result == 0 else { throw TranslationFailure.engine }
        }

        try Task.checkCancellation()
        onGenerating()
        for start in stride(from: 0, to: prompt.count, by: Int(params.n_batch)) {
            try decode(prompt[start...].prefix(Int(params.n_batch)))
        }
        var output = [llama_token]()
        for _ in 0..<1024 {
            try Task.checkCancellation()
            let token = llama_sampler_sample(sampler, context, -1)
            try Task.checkCancellation()
            guard token >= 0 else { throw TranslationFailure.engine }
            if llama_vocab_is_eog(vocab, token) { return try HyMT3.text(output, vocab: vocab) }
            output.append(token)
            try decode([token])
        }
        throw TranslationFailure.incomplete
    }
}

/// One user message and the generation prefix defined by Tencent's Hy-MT3 tokenizer.
/// https://huggingface.co/tencent/Hy-MT3-1.8B/blob/main/chat_template.jinja
private nonisolated struct HyMT3 {
    static let start: llama_token = 120000
    static let user: llama_token = 120006
    static let assistant: llama_token = 120007
    static let end: llama_token = 120020
    private static let boundaries = [
        (start, "<｜hy_begin▁of▁sentence｜>"), (user, "<｜hy_User｜>"),
        (assistant, "<｜hy_Assistant｜>"), (end, "<｜hy_place▁holder▁no▁2｜>")
    ]

    static func matches(_ vocab: OpaquePointer) -> Bool {
        guard llama_vocab_n_tokens(vocab) > end, llama_vocab_bos(vocab) == start,
              llama_vocab_is_eog(vocab, end) else { return false }
        return boundaries.allSatisfy { token, literal in
            guard let text = llama_vocab_get_text(vocab, token) else { return false }
            return String(cString: text) == literal
        }
    }

    let message: String
    private var escapes: [(marker: String, literal: String)] = []

    init(_ request: TranslationRequest) throws {
        guard request.text.utf8.count <= 1_048_576, request.text.count <= 4000 else {
            throw TranslationFailure.inputTooLong
        }
        guard let source = TranslationLanguage(rawValue: request.source),
              let target = TranslationLanguage(rawValue: request.target), source != target else {
            throw TranslationFailure.engine
        }
        let from = request.explicitSource ? " from \(source.name)" : ""
        // Protect literal delimiters as variables. Pick a namespace absent from the source.
        var escaped = request.text
        var prefix = "${NLY_"
        while escaped.contains(prefix) { prefix += "_" }
        for literal in ["<source>", "</source>"] + Self.boundaries.map(\.1) where escaped.contains(literal) {
            let marker = "\(prefix)\(escapes.count)}"
            escapes.append((marker, literal))
            escaped = escaped.replacingOccurrences(of: literal, with: marker)
        }
        message = """
        Translate the text below\(from) into \(target.name). Return only the translation.
        <source>
        \(escaped)
        </source>
        """
    }

    func translation(_ output: String) throws -> String {
        // The model sometimes echoes the prompt's boundary. Remove only an outer
        // boundary and restore literal labels afterwards, without interpreting markup.
        var result = output
        if result.hasPrefix("<source>") { result.removeFirst("<source>".count) }
        if result.hasSuffix("</source>") { result.removeLast("</source>".count) }
        for (marker, literal) in escapes {
            guard result.contains(marker) else { throw TranslationFailure.incomplete }
            result = result.replacingOccurrences(of: marker, with: literal)
        }
        result = result.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !result.isEmpty else { throw TranslationFailure.empty }
        return result
    }

    static func tokens(_ message: String, vocab: OpaquePointer) throws -> [llama_token] {
        // Only these three fixed boundary tokens have special meaning. Everything inside,
        // including strings that spell a role or an end marker, is literal user content.
        var payload = [llama_token](repeating: 0, count: 3000 - 3)
        let count = llama_tokenize(vocab, message, Int32(message.utf8.count), &payload, Int32(payload.count), false, false)
        guard count >= 0 else { throw TranslationFailure.inputTooLong }
        return [start, user] + payload.prefix(Int(count)) + [assistant]
    }

    static func text(_ tokens: [llama_token], vocab: OpaquePointer) throws -> String {
        guard !tokens.isEmpty else { throw TranslationFailure.empty }
        // Decode the entire output at once. A UTF-8 scalar may straddle several tokens.
        let needed = llama_detokenize(vocab, tokens, Int32(tokens.count), nil, 0, true, false)
        guard needed < 0, needed >= -1_048_576 else { throw TranslationFailure.empty }
        var buffer = [CChar](repeating: 0, count: Int(-needed))
        let count = llama_detokenize(vocab, tokens, Int32(tokens.count), &buffer, -needed, true, false)
        guard count == -needed, let text = buffer.withUnsafeBytes({ String(bytes: $0, encoding: .utf8) }) else {
            throw TranslationFailure.engine
        }
        let result = text.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !result.isEmpty else { throw TranslationFailure.empty }
        return result
    }
}
#endif
