package com.meetingcompanion.meeting_companion

import android.content.Context
import android.os.Handler
import android.os.Looper
import android.util.Log
import com.google.ai.edge.litertlm.Backend
import com.google.ai.edge.litertlm.Contents
import com.google.ai.edge.litertlm.ConversationConfig
import com.google.ai.edge.litertlm.Engine
import com.google.ai.edge.litertlm.EngineConfig
import io.flutter.plugin.common.BinaryMessenger
import io.flutter.plugin.common.MethodCall
import io.flutter.plugin.common.MethodChannel
import kotlinx.coroutines.runBlocking
import java.io.File
import java.util.concurrent.Executors

/**
 * Native MethodChannel bridge for Stage 2 on-device LLM inference via Google LiteRT-LM.
 *
 * Channel: `com.meetingcompanion/local_llm`
 * Methods:
 *   - getModelDir() -> String
 *   - loadModel(modelPath: String, maxNumTokens: Int, temperature: Double = 0.0)
 *   - generate(prompt: String) -> String
 *   - unloadModel()
 */
class LocalLlmChannelHandler(
    private val context: Context,
    messenger: BinaryMessenger,
) : MethodChannel.MethodCallHandler {
    companion object {
        const val CHANNEL_NAME = "com.meetingcompanion/local_llm"
        private const val TAG = "LocalLlm"
        private const val MAX_OUTPUT_CHARS = 4000
    }

    private val channel = MethodChannel(messenger, CHANNEL_NAME)
    private val executor = Executors.newSingleThreadExecutor()
    private val mainHandler = Handler(Looper.getMainLooper())

    @Volatile private var engine: Engine? = null
    @Volatile private var loadedModelPath: String? = null
    @Volatile private var maxNumTokens: Int = 2048
    @Volatile private var temperature: Double = 0.0

    init {
        channel.setMethodCallHandler(this)
    }

    override fun onMethodCall(call: MethodCall, result: MethodChannel.Result) {
        when (call.method) {
            "getModelDir" -> handleGetModelDir(result)
            "loadModel" -> handleLoadModel(call, result)
            "generate" -> handleGenerate(call, result)
            "unloadModel" -> handleUnloadModel(result)
            else -> result.notImplemented()
        }
    }

    private fun handleGetModelDir(result: MethodChannel.Result) {
        val dir = File(context.filesDir, "models")
        if (!dir.exists()) {
            dir.mkdirs()
        }
        result.success(dir.absolutePath)
    }

    private fun handleLoadModel(call: MethodCall, result: MethodChannel.Result) {
        val modelPath = call.argument<String>("modelPath")
        val tokens = call.argument<Int>("maxNumTokens") ?: 2048
        val temp = call.argument<Double>("temperature") ?: 0.0

        if (modelPath.isNullOrBlank()) {
            result.error("INVALID_ARGS", "modelPath is required.", null)
            return
        }

        executor.execute {
            try {
                releaseNativeModel()

                val modelFile = File(modelPath)
                if (!modelFile.exists()) {
                    postError(result, "MODEL_NOT_FOUND", "Model bundle not found at: $modelPath")
                    return@execute
                }

                val newEngine = try {
                    Log.i(TAG, "Initializing LiteRT-LM with Backend.GPU()...")
                    val gpuEngine = Engine(
                        EngineConfig(
                            modelPath = modelFile.absolutePath,
                            backend = Backend.GPU(),
                            cacheDir = modelFile.parent,
                        ),
                    )
                    gpuEngine.initialize()
                    Log.i(TAG, "Initialized LiteRT-LM on Backend.GPU().")
                    gpuEngine
                } catch (gpuError: Exception) {
                    Log.w(TAG, "Backend.GPU() init failed; falling back to Backend.CPU().", gpuError)
                    val cpuEngine = Engine(
                        EngineConfig(
                            modelPath = modelFile.absolutePath,
                            backend = Backend.CPU(),
                            cacheDir = modelFile.parent,
                        ),
                    )
                    cpuEngine.initialize()
                    Log.i(TAG, "Initialized LiteRT-LM on Backend.CPU().")
                    cpuEngine
                }

                engine = newEngine
                maxNumTokens = tokens
                temperature = temp
                loadedModelPath = modelFile.absolutePath

                postSuccess(result, null)
            } catch (e: Exception) {
                releaseNativeModel()
                postError(result, "LOAD_FAILED", e.message ?: "Failed to load LiteRT-LM model.")
            }
        }
    }

    private fun handleGenerate(call: MethodCall, result: MethodChannel.Result) {
        val prompt = call.argument<String>("prompt")
        if (prompt.isNullOrBlank()) {
            result.error("INVALID_ARGS", "prompt is required.", null)
            return
        }

        val activeEngine = engine
        if (activeEngine == null || loadedModelPath == null) {
            result.error("MODEL_NOT_LOADED", "Call loadModel() before generate().", null)
            return
        }

        executor.execute {
            try {
                val conversationConfig = ConversationConfig(
                    systemInstruction = Contents.of(
                        "You are a precise Minutes of Meeting extractor. Respond with valid JSON only."
                    ),
                )

                val output = StringBuilder()
                val startMs = System.currentTimeMillis()
                var chunkCount = 0
                Log.i(TAG, "Starting generate() with prompt length=${prompt.length} chars")

                activeEngine.createConversation(conversationConfig).use { conversation ->
                    runBlocking {
                        conversation.sendMessageAsync(prompt).collect { tokenChunk ->
                            val text = tokenChunk.toString()
                            output.append(text)
                            chunkCount++
                            if (chunkCount == 1) {
                                Log.i(TAG, "First token after ${System.currentTimeMillis() - startMs} ms")
                            } else if (chunkCount % 25 == 0) {
                                Log.i(
                                    TAG,
                                    "Generated $chunkCount chunks (${output.length} chars) in ${System.currentTimeMillis() - startMs} ms",
                                )
                            }
                            if (output.length >= MAX_OUTPUT_CHARS) {
                                Log.w(TAG, "Hit MAX_OUTPUT_CHARS=$MAX_OUTPUT_CHARS; stopping.")
                                throw StopGenerationException()
                            }
                        }
                    }
                }

                Log.i(
                    TAG,
                    "Finished generate(): $chunkCount chunks, ${output.length} chars in ${System.currentTimeMillis() - startMs} ms",
                )
                postSuccess(result, output.toString())
            } catch (_: StopGenerationException) {
                Log.w(TAG, "Returning truncated output after reaching safety limit.")
                postError(result, "OUTPUT_TRUNCATED", "Generation exceeded $MAX_OUTPUT_CHARS chars.")
            } catch (e: Exception) {
                Log.e(TAG, "generate() failed", e)
                postError(result, "GENERATE_FAILED", e.message ?: "Inference failed.")
            }
        }
    }

    private fun handleUnloadModel(result: MethodChannel.Result) {
        executor.execute {
            try {
                releaseNativeModel()
                postSuccess(result, null)
            } catch (e: Exception) {
                postError(result, "UNLOAD_FAILED", e.message ?: "Failed to unload model.")
            }
        }
    }

    private fun releaseNativeModel() {
        try {
            engine?.close()
        } catch (_: Exception) {
            // Best-effort cleanup to release native memory.
        } finally {
            engine = null
            loadedModelPath = null
        }
    }

    private fun postSuccess(result: MethodChannel.Result, value: Any?) {
        mainHandler.post { result.success(value) }
    }

    private fun postError(result: MethodChannel.Result, code: String, message: String) {
        mainHandler.post { result.error(code, message, null) }
    }

    fun dispose() {
        channel.setMethodCallHandler(null)
        executor.execute { releaseNativeModel() }
        executor.shutdown()
    }

    private class StopGenerationException : RuntimeException()
}
