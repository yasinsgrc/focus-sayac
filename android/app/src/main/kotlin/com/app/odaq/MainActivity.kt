package com.app.odaq

import com.app.odaq.live.FocusLiveChannel
import io.flutter.embedding.android.FlutterActivity
import io.flutter.embedding.engine.FlutterEngine

class MainActivity : FlutterActivity() {
    override fun configureFlutterEngine(flutterEngine: FlutterEngine) {
        super.configureFlutterEngine(flutterEngine)
        FocusLiveChannel.register(this, flutterEngine.dartExecutor.binaryMessenger)
    }
}
