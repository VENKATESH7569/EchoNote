import 'package:llamadart/llamadart.dart';

/// Runs real abstractive LLM inference completely offline and on-device via
/// llamadart (llama.cpp GGUF) on both Windows and Android.
class LocalLlmService {
  LlamaEngine? _engine;
  String? _loadedModelPath;

  bool get isLoaded => _engine != null && _engine!.isReady;
  String? get loadedModelPath => _loadedModelPath;

  Future<void> ensureLoaded(String ggufPath) async {
    if (_engine != null && _engine!.isReady && _loadedModelPath == ggufPath) {
      return;
    }
    await dispose();

    final engine = await LlamaEngine.load(
      LlamaModel(ModelSource.path(ggufPath)),
      params: const ModelParams(
        contextSize: 4096,
      ),
    );
    _engine = engine;
    _loadedModelPath = ggufPath;
  }

  Future<String?> complete({
    required String ggufPath,
    required String systemPrompt,
    required String userPrompt,
    int maxTokens = 900,
  }) async {
    await ensureLoaded(ggufPath);
    final engine = _engine;
    if (engine == null || !engine.isReady) return null;

    final messages = [
      LlamaChatMessage.fromText(
        role: LlamaChatRole.system,
        text: systemPrompt,
      ),
      LlamaChatMessage.fromText(
        role: LlamaChatRole.user,
        text: userPrompt,
      ),
    ];

    final completion = await engine.complete(
      messages,
      enableThinking: false,
      params: GenerationParams(
        maxTokens: maxTokens,
        temp: 0.25,
        topP: 0.9,
      ),
    );
    return completion.text.trim();
  }

  Future<void> dispose() async {
    final engine = _engine;
    _engine = null;
    _loadedModelPath = null;
    if (engine != null && !engine.isDisposed) {
      await engine.dispose();
    }
  }
}
