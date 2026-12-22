package com.iwaraflow.iwara_flow

import android.content.Context
import android.content.Intent
import android.content.pm.PackageManager
import android.media.AudioManager
import android.net.Uri
import android.os.Build
import android.provider.Settings
import android.view.WindowManager
import androidx.core.content.FileProvider
import io.flutter.embedding.android.FlutterActivity
import io.flutter.embedding.engine.FlutterEngine
import io.flutter.plugin.common.MethodChannel
import java.io.File

class MainActivity : FlutterActivity() {
    @Suppress("DEPRECATION")
    override fun configureFlutterEngine(flutterEngine: FlutterEngine) {
        super.configureFlutterEngine(flutterEngine)
        MethodChannel(flutterEngine.dartExecutor.binaryMessenger,
            "com.iwaraflow.iwara_flow/app_updater").setMethodCallHandler { call, result ->
            try {
                when (call.method) {
                    "getAppVersion" -> {
                        val info = if (Build.VERSION.SDK_INT >= 33)
                            packageManager.getPackageInfo(packageName, PackageManager.PackageInfoFlags.of(0L))
                        else packageManager.getPackageInfo(packageName, 0)
                        val code = if (Build.VERSION.SDK_INT >= 28) info.longVersionCode else info.versionCode.toLong()
                        result.success(mapOf("versionName" to (info.versionName ?: ""), "versionCode" to code,
                            "abi" to Build.SUPPORTED_ABIS.firstOrNull()))
                    }
                    "installApk" -> {
                        val file = File(requireNotNull(call.argument<String>("path")))
                        require(file.isFile)
                        val uri = FileProvider.getUriForFile(this, "$packageName.update_fileprovider", file)
                        if (Build.VERSION.SDK_INT >= 26 && !packageManager.canRequestPackageInstalls()) {
                            startActivity(Intent(Settings.ACTION_MANAGE_UNKNOWN_APP_SOURCES, Uri.parse("package:$packageName")))
                            result.success("needs_permission")
                        } else {
                            startActivity(Intent(Intent.ACTION_VIEW).apply {
                                setDataAndType(uri, "application/vnd.android.package-archive")
                                addFlags(Intent.FLAG_GRANT_READ_URI_PERMISSION or Intent.FLAG_ACTIVITY_NEW_TASK)
                            })
                            result.success("started")
                        }
                    }
                    else -> result.notImplemented()
                }
            } catch (e: Exception) {
                result.error("updater", e.message, null)
            }
        }

        MethodChannel(flutterEngine.dartExecutor.binaryMessenger,
            "com.iwaraflow.iwara_flow/player_device").setMethodCallHandler { call, result ->
            try {
                when (call.method) {
                    "getBrightness" -> {
                        val current = window.attributes.screenBrightness
                        if (current >= 0f) {
                            result.success(current.toDouble().coerceIn(0.01, 1.0))
                        } else {
                            val f = Settings.System.getFloat(
                                contentResolver, "screen_brightness_float", Float.NaN
                            )
                            if (!f.isNaN() && f >= 0f && f <= 1f) {
                                result.success(f.toDouble().coerceIn(0.01, 1.0))
                                return@setMethodCallHandler
                            }
                            val sys = Settings.System.getInt(
                                contentResolver,
                                Settings.System.SCREEN_BRIGHTNESS,
                                128
                            )
                            val resId = resources.getIdentifier(
                                "config_screenBrightnessSettingMaximum",
                                "integer",
                                "android"
                            )
                            val rawMax = if (resId > 0) {
                                resources.getInteger(resId).coerceAtLeast(1)
                            } else {
                                255
                            }
                            val effectiveMax = when {
                                sys <= rawMax -> rawMax
                                sys <= 1023 -> 1023
                                sys <= 2047 -> 2047
                                sys <= 4095 -> 4095
                                sys <= 8191 -> 8191
                                sys <= 16383 -> 16383
                                else -> sys
                            }
                            result.success((sys.toDouble() / effectiveMax.toDouble()).coerceIn(0.01, 1.0))
                        }
                    }
                    "setBrightness" -> {
                        val value = (call.argument<Number>("value")?.toFloat() ?: 0.5f).coerceIn(0.01f, 1.0f)
                        val attrs = window.attributes
                        attrs.screenBrightness = value
                        window.attributes = attrs
                        result.success(true)
                    }
                    "resetBrightness" -> {
                        val attrs = window.attributes
                        attrs.screenBrightness = WindowManager.LayoutParams.BRIGHTNESS_OVERRIDE_NONE
                        window.attributes = attrs
                        result.success(true)
                    }
                    "getVolume" -> {
                        val audioManager = getSystemService(Context.AUDIO_SERVICE) as AudioManager
                        val max = audioManager.getStreamMaxVolume(AudioManager.STREAM_MUSIC).coerceAtLeast(1)
                        val cur = audioManager.getStreamVolume(AudioManager.STREAM_MUSIC)
                        result.success((cur.toDouble() / max.toDouble()).coerceIn(0.0, 1.0))
                    }
                    "setVolume" -> {
                        val audioManager = getSystemService(Context.AUDIO_SERVICE) as AudioManager
                        val max = audioManager.getStreamMaxVolume(AudioManager.STREAM_MUSIC).coerceAtLeast(1)
                        val level = (call.argument<Number>("value")?.toDouble() ?: 0.5).coerceIn(0.0, 1.0)
                        val target = Math.round(level * max).toInt().coerceIn(0, max)
                        audioManager.setStreamVolume(AudioManager.STREAM_MUSIC, target, 0)
                        result.success(true)
                    }
                    else -> result.notImplemented()
                }
            } catch (e: Exception) {
                result.error("player_device", e.message, null)
            }
        }
    }
}
