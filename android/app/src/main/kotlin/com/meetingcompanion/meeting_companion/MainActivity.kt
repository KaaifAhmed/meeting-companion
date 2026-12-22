package com.meetingcompanion.meeting_companion

import io.flutter.embedding.android.FlutterActivity
import io.flutter.embedding.engine.FlutterEngine

class MainActivity : FlutterActivity() {
    private var llmChannelHandler: LocalLlmChannelHandler? = null

    override fun configureFlutterEngine(flutterEngine: FlutterEngine) {
        super.configureFlutterEngine(flutterEngine)
        llmChannelHandler = LocalLlmChannelHandler(
            applicationContext,
            flutterEngine.dartExecutor.binaryMessenger,
        )
    }

    override fun onDestroy() {
        llmChannelHandler?.dispose()
        llmChannelHandler = null
        super.onDestroy()
    }
}
