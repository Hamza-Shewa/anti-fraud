package dev.shewa.flutter_anti_virtuals

import android.app.Activity
import android.content.Context
import android.view.View
import io.flutter.embedding.engine.plugins.FlutterPlugin
import io.flutter.embedding.engine.plugins.activity.ActivityAware
import io.flutter.embedding.engine.plugins.activity.ActivityPluginBinding
import io.flutter.plugin.common.EventChannel
import io.flutter.plugin.common.MethodCall
import io.flutter.plugin.common.MethodChannel
import io.flutter.plugin.common.MethodChannel.MethodCallHandler
import io.flutter.plugin.common.MethodChannel.Result
import java.util.concurrent.ExecutorService
import java.util.concurrent.Executors

class FlutterAntiVirtualsPlugin : FlutterPlugin, ActivityAware, MethodCallHandler, EventChannel.StreamHandler {
    private lateinit var channel: MethodChannel
    private lateinit var changes: EventChannel
    private var watcher: NetworkWatcher? = null
    private var displays: DisplayWatcher? = null
    private var calls: CallWatcher? = null
    private var sink: EventChannel.EventSink? = null
    private lateinit var screenshotChannel: EventChannel
    private val screenshots = ScreenshotWatcher()
    private lateinit var overlayChannel: EventChannel
    internal val overlays = OverlayWatcher()
    private lateinit var leavingChannel: EventChannel
    internal val leaving = LeaveWatcher(later = { delay, action -> mainHandler.postDelayed(action, delay) })
    internal val cover = InstantCover(
        open = { activity, shown -> CoverSurfaceView.open(activity, shown) { leaving.onTouched() } },
        whenReady = { activity, action -> activity.findViewById<View>(android.R.id.content)?.post(action) }
    )
    private val protector = ScreenProtector()
    private var activity: Activity? = null
    private lateinit var context: Context
    private lateinit var integrity: PlayIntegrity
    private var worker: ExecutorService? = null
    private val mainHandler by lazy { android.os.Handler(android.os.Looper.getMainLooper()) }

    override fun onAttachedToEngine(binding: FlutterPlugin.FlutterPluginBinding) {
        context = binding.applicationContext
        integrity = PlayIntegrity(context)
        worker = Executors.newSingleThreadExecutor()
        channel = MethodChannel(binding.binaryMessenger, "flutter_anti_virtuals")
        channel.setMethodCallHandler(this)
        changes = EventChannel(binding.binaryMessenger, "flutter_anti_virtuals/changes")
        changes.setStreamHandler(this)
        screenshotChannel = EventChannel(binding.binaryMessenger, "flutter_anti_virtuals/screenshots")
        screenshotChannel.setStreamHandler(object : EventChannel.StreamHandler {
            override fun onListen(arguments: Any?, events: EventChannel.EventSink) =
                screenshots.listen { events.success("screenshot") }

            override fun onCancel(arguments: Any?) = screenshots.stop()
        })
        overlayChannel = EventChannel(binding.binaryMessenger, "flutter_anti_virtuals/overlays")
        overlayChannel.setStreamHandler(object : EventChannel.StreamHandler {
            override fun onListen(arguments: Any?, events: EventChannel.EventSink) =
                overlays.listen { events.success(it) }

            override fun onCancel(arguments: Any?) = overlays.stop()
        })
        leavingChannel = EventChannel(binding.binaryMessenger, "flutter_anti_virtuals/leaving")
        leavingChannel.setStreamHandler(onLeaving)
    }

    internal val onLeaving = object : EventChannel.StreamHandler {
        override fun onListen(arguments: Any?, events: EventChannel.EventSink) =
            leaving.listen {
                if (it == CoverReason.RECENTS) cover.show() else cover.hide()
                events.success(it?.wire)
            }

        override fun onCancel(arguments: Any?) {
            leaving.stop()
            clearCovers()
        }
    }

    override fun onListen(arguments: Any?, events: EventChannel.EventSink) {
        sink = events
        watcher?.stop()
        displays?.stop()
        val next = NetworkWatcher(context) { events.success("network") }
        try {
            next.start()
            watcher = next
        } catch (e: Throwable) {
            next.stop()
            events.error("watch_failed", e.message, null)
        }
        // Casting or a cable display starting is as relevant as a VPN starting.
        try {
            displays = DisplayWatcher(context, mainHandler) { events.success("capture") }.also { it.start() }
        } catch (_: Throwable) {
        }
        // So is a call starting: scams run while the victim is on the phone.
        try {
            calls = CallWatcher(context) { events.success("call") }.also { it.start() }
        } catch (_: Throwable) {
        }
    }

    override fun onCancel(arguments: Any?) {
        sink = null
        watcher?.stop()
        watcher = null
        displays?.stop()
        displays = null
        calls?.stop()
        calls = null
    }

    override fun onAttachedToActivity(binding: ActivityPluginBinding) = attach(binding.activity)

    override fun onDetachedFromActivityForConfigChanges() = detach()

    override fun onReattachedToActivityForConfigChanges(binding: ActivityPluginBinding) = attach(binding.activity)

    override fun onDetachedFromActivity() = detach()

    private fun attach(next: Activity) {
        activity = next
        protector.attach(next) { sink?.success("capture") }
        screenshots.attach(next)
        overlays.attach(next)
        leaving.attach(next)
        cover.attach(next)
    }

    private fun detach() {
        protector.detach()
        screenshots.detach()
        overlays.detach()
        leaving.detach()
        cover.detach()
        activity = null
    }

    private fun clearCovers() {
        cover.clear()
        protector.hiddenInRecents = false
    }

    @Suppress("UNCHECKED_CAST")
    override fun onMethodCall(call: MethodCall, result: Result) {
        when (call.method) {
            "scan" -> {
                val config = ScanConfig.from(call.arguments as? Map<String, Any?>)
                // Package, KeyStore and /proc reads are blocking; keep them off the UI thread.
                val executor = worker
                if (executor == null) {
                    result.error("detached", "Plugin is not attached to an engine", null)
                    return
                }
                executor.execute {
                    val report = AntiVirtualScanner(context).scan(config)
                    mainHandler.post { result.success(report) }
                }
            }
            "signPayload" -> {
                val args = call.arguments as? Map<String, Any?>
                val nonce = args?.get("nonce") as? String
                val payload = args?.get("payload") as? String
                val executor = worker
                if (nonce == null || payload == null) {
                    result.error("bad_arguments", "nonce and payload are required", null)
                    return
                }
                if (executor == null) {
                    result.error("detached", "Plugin is not attached to an engine", null)
                    return
                }
                // Key generation can take a while on secure hardware.
                executor.execute {
                    try {
                        val signed = DeviceKey.sign(nonce, payload.toByteArray(Charsets.UTF_8))
                        mainHandler.post { result.success(signed) }
                    } catch (e: Exception) {
                        mainHandler.post { result.error("sign_failed", e.message, null) }
                    }
                }
            }
            "attest" -> {
                val args = call.arguments as? Map<String, Any?>
                val payload = args?.get("payload") as? String
                if (payload == null) {
                    result.error("bad_arguments", "payload is required", null)
                    return
                }
                val project = (args["cloudProjectNumber"] as? Number)?.toLong()
                // The Play Integrity callbacks arrive on the main thread.
                val reply = { outcome: kotlin.Result<Map<String, Any>> ->
                    outcome.fold(
                        onSuccess = { result.success(it) },
                        onFailure = { result.error("attest_failed", it.message, it.javaClass.simpleName) }
                    )
                }
                if (args["playIntegrity"] != "standard") {
                    integrity.requestClassic(payload, project, reply)
                } else if (project == null) {
                    result.error("bad_arguments", "standard requests need a cloudProjectNumber", null)
                } else {
                    integrity.requestStandard(payload, project, reply)
                }
            }
            "prepareIntegrity" -> {
                val project = ((call.arguments as? Map<String, Any?>)?.get("cloudProjectNumber") as? Number)?.toLong()
                if (project == null) {
                    result.error("bad_arguments", "cloudProjectNumber is required", null)
                    return
                }
                integrity.prepare(project) { outcome ->
                    outcome.fold(
                        onSuccess = { result.success(true) },
                        onFailure = { result.error("prepare_failed", it.message, it.javaClass.simpleName) }
                    )
                }
            }
            "showIntegrityDialog" -> {
                val typeCode = ((call.arguments as? Map<String, Any?>)?.get("typeCode") as? Number)?.toInt()
                if (typeCode == null) {
                    result.error("bad_arguments", "typeCode is required", null)
                    return
                }
                val current = activity ?: return result.success("unavailable")
                integrity.showDialog(current, typeCode) { outcome ->
                    outcome.fold(
                        onSuccess = { result.success(it) },
                        onFailure = { result.error("dialog_failed", it.message, it.javaClass.simpleName) }
                    )
                }
            }
            "rebindDevice" -> {
                val executor = worker
                if (executor == null) {
                    result.error("detached", "Plugin is not attached to an engine", null)
                    return
                }
                // Same thread as the scans, so a rebind never races a binding check.
                executor.execute {
                    try {
                        DeviceBinding(context).rebind()
                        mainHandler.post { result.success(true) }
                    } catch (e: Exception) {
                        mainHandler.post { result.error("rebind_failed", e.message, null) }
                    }
                }
            }
            "setScreenProtection" -> {
                val config = ScreenProtectionConfig.from(call.arguments as? Map<String, Any?>)
                result.success(protector.apply(config))
            }
            "setRecentsCover" -> {
                val map = call.arguments as? Map<String, Any?> ?: emptyMap()
                val id = (map["id"] as? Number)?.toInt()
                val picture = CoverPicture.from(map)
                val place = CoverPlace.from(map)
                if (id == null || (map["pixels"] != null && (picture == null || place == null))) {
                    result.error("bad_cover", "The cover is incomplete.", null)
                    return
                }
                cover.set(id, picture, place)
                protector.hiddenInRecents = cover.wanted
                result.success(null)
            }
            "removeRecentsCover" -> {
                (call.arguments as? Number)?.let { cover.remove(it.toInt()) }
                protector.hiddenInRecents = cover.wanted
                result.success(null)
            }
            "holdBackButton" -> {
                overlays.holdBack = call.arguments == true
                result.success(null)
            }
            "openOverlaySettings" -> result.success(OverlaySettings.open(activity, context))
            "appIcon" -> {
                val executor = worker
                if (executor == null) {
                    result.error("detached", "Plugin is not attached to an engine", null)
                    return
                }
                executor.execute {
                    try {
                        val png = AppIcon.png(context)
                        mainHandler.post { result.success(png) }
                    } catch (e: Exception) {
                        mainHandler.post { result.error("icon_failed", e.message, null) }
                    }
                }
            }
            else -> result.notImplemented()
        }
    }

    override fun onDetachedFromEngine(binding: FlutterPlugin.FlutterPluginBinding) {
        channel.setMethodCallHandler(null)
        changes.setStreamHandler(null)
        screenshotChannel.setStreamHandler(null)
        screenshots.stop()
        overlayChannel.setStreamHandler(null)
        overlays.stop()
        leavingChannel.setStreamHandler(null)
        leaving.stop()
        clearCovers()
        calls?.stop()
        calls = null
        watcher?.stop()
        watcher = null
        displays?.stop()
        displays = null
        worker?.shutdown()
        worker = null
    }
}
