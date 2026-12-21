package com.evalaudio.eval_audio

import android.Manifest
import android.content.Context
import android.content.Intent
import android.content.pm.PackageManager
import android.media.AudioDeviceInfo
import android.media.AudioManager
import android.os.Build
import android.os.Handler
import android.os.Looper
import android.provider.Settings
import io.flutter.embedding.android.FlutterActivity
import io.flutter.embedding.engine.FlutterEngine
import io.flutter.plugin.common.MethodChannel

class MainActivity : FlutterActivity() {
    companion object {
        private const val CHANNEL_NAME = "com.evalaudio.eval_audio/android_platform"
        private const val AUDIO_PERMISSION_REQUEST_CODE = 7072
    }

    private var methodChannel: MethodChannel? = null
    private var pendingPermissionResult: MethodChannel.Result? = null
    private val mainHandler = Handler(Looper.getMainLooper())

    override fun configureFlutterEngine(flutterEngine: FlutterEngine) {
        super.configureFlutterEngine(flutterEngine)

        val channel = MethodChannel(
            flutterEngine.dartExecutor.binaryMessenger,
            CHANNEL_NAME
        )
        methodChannel = channel

        EvalAudioMediaService.actionDispatcher = { action, value ->
            mainHandler.post {
                val payload = HashMap<String, Any?>()
                payload["action"] = action
                payload["value"] = value
                methodChannel?.invokeMethod("onMediaAction", payload)
            }
        }

        channel.setMethodCallHandler { call, result ->
            when (call.method) {
                "updateMediaState" -> {
                    val intent = Intent(this, EvalAudioMediaService::class.java).apply {
                        action = EvalAudioMediaService.ACTION_UPDATE_STATE
                        putExtra(
                            EvalAudioMediaService.EXTRA_TITLE,
                            call.argument<String>("title") ?: "EvalAudio"
                        )
                        putExtra(
                            EvalAudioMediaService.EXTRA_ARTIST,
                            call.argument<String>("artist") ?: "Lossless Audio"
                        )
                        putExtra(
                            EvalAudioMediaService.EXTRA_ALBUM,
                            call.argument<String>("album") ?: ""
                        )
                        putExtra(
                            EvalAudioMediaService.EXTRA_COVER_PATH,
                            call.argument<String>("coverPath")
                        )
                        putExtra(
                            EvalAudioMediaService.EXTRA_IS_PLAYING,
                            call.argument<Boolean>("isPlaying") ?: false
                        )
                        putExtra(
                            EvalAudioMediaService.EXTRA_POSITION_MS,
                            (call.argument<Number>("positionMs") ?: 0).toLong()
                        )
                        putExtra(
                            EvalAudioMediaService.EXTRA_DURATION_MS,
                            (call.argument<Number>("durationMs") ?: 0).toLong()
                        )
                        putExtra(
                            EvalAudioMediaService.EXTRA_PLAYBACK_RATE,
                            (call.argument<Number>("playbackRate") ?: 1.0).toFloat()
                        )
                    }
                    try {
                        if (Build.VERSION.SDK_INT >= Build.VERSION_CODES.O) {
                            startForegroundService(intent)
                        } else {
                            startService(intent)
                        }
                        result.success(true)
                    } catch (e: Exception) {
                        result.success(false)
                    }
                }

                "stopMediaService" -> {
                    val intent = Intent(this, EvalAudioMediaService::class.java).apply {
                        action = EvalAudioMediaService.ACTION_STOP
                    }
                    try {
                        startService(intent)
                    } catch (_: Exception) {
                        stopService(Intent(this, EvalAudioMediaService::class.java))
                    }
                    result.success(true)
                }

                "requestAudioPermission" -> handleAudioPermissionRequest(result)

                "getBluetoothAudioInfo" -> result.success(detectActiveAudioRoute())

                "requestBatteryOptimizationExemption" -> {
                    try {
                        val intent = Intent(Settings.ACTION_IGNORE_BATTERY_OPTIMIZATION_SETTINGS).apply {
                            addFlags(Intent.FLAG_ACTIVITY_NEW_TASK)
                        }
                        startActivity(intent)
                        result.success(true)
                    } catch (_: Exception) {
                        result.success(false)
                    }
                }

                else -> result.notImplemented()
            }
        }
    }

    private fun handleAudioPermissionRequest(result: MethodChannel.Result) {
        val required = mutableListOf<String>()
        if (Build.VERSION.SDK_INT >= Build.VERSION_CODES.TIRAMISU) {
            if (checkSelfPermission(Manifest.permission.READ_MEDIA_AUDIO) != PackageManager.PERMISSION_GRANTED) {
                required.add(Manifest.permission.READ_MEDIA_AUDIO)
            }
            if (checkSelfPermission(Manifest.permission.POST_NOTIFICATIONS) != PackageManager.PERMISSION_GRANTED) {
                required.add(Manifest.permission.POST_NOTIFICATIONS)
            }
        } else {
            if (checkSelfPermission(Manifest.permission.READ_EXTERNAL_STORAGE) != PackageManager.PERMISSION_GRANTED) {
                required.add(Manifest.permission.READ_EXTERNAL_STORAGE)
            }
        }

        if (required.isEmpty()) {
            result.success(true)
            return
        }

        pendingPermissionResult?.success(false)
        pendingPermissionResult = result
        requestPermissions(required.toTypedArray(), AUDIO_PERMISSION_REQUEST_CODE)
    }

    private fun detectActiveAudioRoute(): String {
        val audioManager = getSystemService(Context.AUDIO_SERVICE) as? AudioManager
            ?: return "Hi-Res AudioTrack"
        val outputs = audioManager.getDevices(AudioManager.GET_DEVICES_OUTPUTS)
        for (dev in outputs) {
            when (dev.type) {
                AudioDeviceInfo.TYPE_USB_DEVICE,
                AudioDeviceInfo.TYPE_USB_HEADSET -> {
                    return "USB DAC • ${dev.productName} (Direct Hi-Res)"
                }
                AudioDeviceInfo.TYPE_BLUETOOTH_A2DP -> {
                    return "Bluetooth A2DP • ${dev.productName}"
                }
                AudioDeviceInfo.TYPE_WIRED_HEADPHONES,
                AudioDeviceInfo.TYPE_WIRED_HEADSET -> {
                    return "Wired 3.5mm Headphones (Direct)"
                }
            }
        }
        return "Built-in Speaker • AudioTrack"
    }

    override fun onRequestPermissionsResult(
        requestCode: Int,
        permissions: Array<out String>,
        grantResults: IntArray
    ) {
        if (requestCode == AUDIO_PERMISSION_REQUEST_CODE) {
            val audioPerm = if (Build.VERSION.SDK_INT >= Build.VERSION_CODES.TIRAMISU) {
                Manifest.permission.READ_MEDIA_AUDIO
            } else {
                Manifest.permission.READ_EXTERNAL_STORAGE
            }
            val granted = checkSelfPermission(audioPerm) == PackageManager.PERMISSION_GRANTED
            pendingPermissionResult?.success(granted)
            pendingPermissionResult = null
            return
        }
        super.onRequestPermissionsResult(requestCode, permissions, grantResults)
    }

    override fun onDestroy() {
        EvalAudioMediaService.actionDispatcher = null
        methodChannel?.setMethodCallHandler(null)
        methodChannel = null
        super.onDestroy()
    }
}
