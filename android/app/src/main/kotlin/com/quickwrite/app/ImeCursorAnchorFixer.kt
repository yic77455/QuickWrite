package com.quickwrite.app

import android.content.Context
import android.graphics.Matrix
import android.util.Log
import android.view.View
import android.view.inputmethod.CursorAnchorInfo
import android.view.inputmethod.InputConnectionWrapper
import android.view.inputmethod.InputMethodManager
import io.flutter.embedding.android.FlutterActivity
import io.flutter.embedding.android.FlutterView
import io.flutter.plugin.common.BinaryMessenger
import io.flutter.plugin.common.MethodChannel
import io.flutter.plugin.editing.InputConnectionAdaptor
import io.flutter.plugin.editing.TextInputPlugin
import java.lang.reflect.Method

/**
 * 把 Flutter 侧计算的光标矩形补进 Android 输入法收到的 CursorAnchorInfo。
 *
 * 引擎只上报选区与组合文本索引，不含屏幕坐标，导致部分输入法候选栏固定在屏幕顶部。
 * 这里读取引擎生成的锚点信息，加入插入标记坐标后回传给输入法。
 */
class ImeCursorAnchorFixer(private val activity: FlutterActivity) {
    private var cachedView: View? = null
    private var anchorInfoMethod: Method? = null
    private var cachedRect: CursorRect? = null

    fun register(messenger: BinaryMessenger) {
        MethodChannel(messenger, CHANNEL_NAME).setMethodCallHandler { call, result ->
            if (call.method != METHOD_UPDATE) {
                result.notImplemented()
                return@setMethodCallHandler
            }
            val args = call.arguments as? Map<*, *>
            if (args == null) {
                result.error("INVALID_ARGS", "Expected cursor rect map", null)
                return@setMethodCallHandler
            }
            cachedRect = CursorRect(
                x = mapDouble(args, "x"),
                y = mapDouble(args, "y"),
                width = mapDouble(args, "width"),
                height = mapDouble(args, "height"),
                textHeight = mapDouble(args, "textHeight"),
                dpr = mapDouble(args, "dpr").takeIf { it > 0 } ?: 1.0,
                selectionStart = mapInt(args, "selectionStart"),
                selectionEnd = mapInt(args, "selectionEnd"),
                composingStart = mapInt(args, "composingStart"),
                composingEnd = mapInt(args, "composingEnd"),
            )
            sendAnchorInfo()
            result.success(null)
        }
    }

    /** 输入连接建立后包装一次，让输入法请求光标更新时也能带上坐标 */
    private fun ensureWrappedAdaptor(plugin: TextInputPlugin): InputConnectionAdaptor? {
        val field = TextInputPlugin::class.java.getDeclaredField("lastInputConnection")
        field.isAccessible = true
        return when (val connection = field.get(plugin)) {
            is CursorConnectionWrapper -> connection.targetAdaptor
            is InputConnectionAdaptor -> {
                field.set(plugin, CursorConnectionWrapper(connection, this))
                connection
            }
            else -> null
        }
    }

    private fun resolveView(): View? {
        cachedView?.takeIf { it.isAttachedToWindow }?.let { return it }
        cachedView = activity.findViewById<View>(FlutterActivity.FLUTTER_VIEW_ID)
        return cachedView
    }

    /** TextInputPlugin 未注册到插件表，实例由 FlutterView 持有 */
    private fun resolvePlugin(view: View): TextInputPlugin? {
        val field = FlutterView::class.java.getDeclaredField("textInputPlugin")
        field.isAccessible = true
        return field.get(view) as? TextInputPlugin
    }

    /** 引擎的 getCursorAnchorInfo 是私有方法，反射读取以复用其选区与组合文本 */
    private fun readEngineAnchorInfo(adaptor: InputConnectionAdaptor): CursorAnchorInfo? {
        try {
            val method = anchorInfoMethod ?: InputConnectionAdaptor::class.java
                .getDeclaredMethod("getCursorAnchorInfo")
                .apply { isAccessible = true }
                .also { anchorInfoMethod = it }
            return method.invoke(adaptor) as? CursorAnchorInfo
        } catch (e: Exception) {
            Log.w(TAG, "read CursorAnchorInfo failed: ${e.message}")
            return null
        }
    }

    /** 将缓存的光标矩形与引擎选区合并后回传给输入法 */
    fun sendAnchorInfo() {
        val rect = cachedRect ?: return
        val view = try {
            resolveView()
        } catch (e: Exception) {
            Log.w(TAG, "resolve FlutterView failed: ${e.message}")
            return
        } ?: return
        val plugin = try {
            resolvePlugin(view)
        } catch (e: Exception) {
            Log.w(TAG, "resolve TextInputPlugin failed: ${e.message}")
            return
        } ?: return
        val adaptor = try {
            ensureWrappedAdaptor(plugin)
        } catch (e: Exception) {
            Log.w(TAG, "wrap input connection failed: ${e.message}")
            return
        } ?: return

        val engineInfo = readEngineAnchorInfo(adaptor)
        val builder = CursorAnchorInfo.Builder()
            // Dart 上报的已是屏幕像素，矩阵保持单位变换即可
            .setMatrix(Matrix())

        val selectionStart = engineInfo?.selectionStart?.takeIf { it >= 0 } ?: rect.selectionStart
        val selectionEnd = engineInfo?.selectionEnd?.takeIf { it >= 0 } ?: rect.selectionEnd
        if (selectionStart >= 0 && selectionEnd >= 0) {
            builder.setSelectionRange(selectionStart, selectionEnd)
        }

        val composingStart = engineInfo?.composingTextStart?.takeIf { it >= 0 } ?: rect.composingStart
        if (composingStart >= 0) {
            val composingText = engineInfo?.composingText?.takeIf { it.isNotEmpty() } ?: ""
            builder.setComposingText(composingStart, composingText)
        }

        val location = IntArray(2)
        view.getLocationOnScreen(location)
        val scale = rect.dpr.toFloat()
        val left = location[0] + rect.x.toFloat() * scale
        val top = location[1] + rect.y.toFloat() * scale
        val right = left + rect.width.toFloat() * scale
        val bottom = top + rect.height.toFloat() * scale
        val baseline = top + rect.textHeight.toFloat() * scale * 0.8f

        builder.setInsertionMarkerLocation(
            left,
            top,
            baseline,
            bottom,
            CursorAnchorInfo.FLAG_HAS_VISIBLE_REGION,
        )
        if (composingStart >= 0 && rect.composingEnd > composingStart) {
            builder.addCharacterBounds(
                composingStart,
                left,
                top,
                right,
                bottom,
                CursorAnchorInfo.FLAG_HAS_VISIBLE_REGION,
            )
        }

        val imm = view.context.getSystemService(Context.INPUT_METHOD_SERVICE) as? InputMethodManager
            ?: return
        try {
            imm.updateCursorAnchorInfo(view, builder.build())
        } catch (e: Exception) {
            Log.w(TAG, "update CursorAnchorInfo failed: ${e.message}")
        }
    }

    private class CursorConnectionWrapper(
        val targetAdaptor: InputConnectionAdaptor,
        private val owner: ImeCursorAnchorFixer,
    ) : InputConnectionWrapper(targetAdaptor, true) {
        override fun requestCursorUpdates(cursorUpdateMode: Int): Boolean {
            val handled = super.requestCursorUpdates(cursorUpdateMode)
            // 引擎发出的是不含坐标的锚点，随后用带坐标的版本覆盖
            handler?.post { owner.sendAnchorInfo() } ?: owner.sendAnchorInfo()
            return handled
        }
    }

    private data class CursorRect(
        val x: Double,
        val y: Double,
        val width: Double,
        val height: Double,
        val textHeight: Double,
        val dpr: Double,
        val selectionStart: Int,
        val selectionEnd: Int,
        val composingStart: Int,
        val composingEnd: Int,
    )

    private fun mapDouble(args: Map<*, *>, key: String): Double =
        (args[key] as? Number)?.toDouble() ?: 0.0

    private fun mapInt(args: Map<*, *>, key: String): Int =
        (args[key] as? Number)?.toInt() ?: -1

    private companion object {
        const val TAG = "ImeCursorAnchorFixer"
        const val CHANNEL_NAME = "ime_cursor_channel"
        const val METHOD_UPDATE = "updateCursorPosition"
    }
}
