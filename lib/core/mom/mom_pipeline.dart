import '../llm/local_llm_adapter.dart';
import '../models/mom_report.dart';
import '../models/utterance.dart';
import 'mom_json_validator.dart';
import 'mom_prompt_builder.dart';
import 'transcript_chunker.dart';

/// Result returned by [MomPipeline.generateMom].
class MomPipelineResult {
  final MomReport report;
  final int chunkCount;
  final bool allChunksValidJson;
  final List<String> warnings;

  const MomPipelineResult({
    required this.report,
    required this.chunkCount,
    required this.allChunksValidJson,
    this.warnings = const [],
  });
}

/// Stage 2 orchestrator: chunks transcript when needed, runs deterministic
/// single-call inference via [LocalLlmAdapter], validates JSON, and merges.
class MomPipeline {
  final LocalLlmAdapter llmAdapter;
  final TranscriptChunker chunker;
  final MomPromptBuilder promptBuilder;
  final MomJsonValidator validator;

  const MomPipeline({
    required this.llmAdapter,
    this.chunker = const TranscriptChunker(),
    this.promptBuilder = const MomPromptBuilder(),
    this.validator = const MomJsonValidator(),
  });

  /// Generates a structured [MomReport] from [utterances].
  ///
  /// When [targetChunkCount] is provided, the transcript is split evenly into
  /// that many utterance-aligned chunks instead of using the default character
  /// cutoff.
  ///
  /// The caller is responsible for calling `llmAdapter.loadModel(...)` before
  /// invoking this method and `llmAdapter.unloadModel()` after the session ends.
  Future<MomPipelineResult> generateMom(
    List<Utterance> utterances, {
    int? targetChunkCount,
  }) async {
    if (utterances.isEmpty) {
      return MomPipelineResult(
        report: MomReport.empty(),
        chunkCount: 0,
        allChunksValidJson: true,
      );
    }

    final chunks = (targetChunkCount != null && targetChunkCount > 0)
        ? chunker.chunkInto(utterances, targetChunkCount)
        : chunker.chunk(utterances);
    final chunkReports = <MomReport>[];
    final warnings = <String>[];
    var allValid = true;

    for (var i = 0; i < chunks.length; i++) {
      final prompt = promptBuilder.buildPrompt(
        chunks[i],
        chunkIndex: i,
        totalChunks: chunks.length,
      );
      final rawOutput = await llmAdapter.generate(prompt);
      final parsed = validator.parseAndValidate(rawOutput);

      chunkReports.add(parsed.report);
      if (!parsed.isValidJson) {
        allValid = false;
      }
      for (final warning in parsed.warnings) {
        warnings.add('[chunk ${i + 1}/${chunks.length}] $warning');
      }
    }

    final merged = validator.merge(chunkReports);
    return MomPipelineResult(
      report: merged,
      chunkCount: chunks.length,
      allChunksValidJson: allValid,
      warnings: warnings,
    );
  }
}
