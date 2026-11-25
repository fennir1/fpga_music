package com.wuxianqin.app.ui

import com.wuxianqin.app.AppState
import com.wuxianqin.app.DeviceParam

internal data class ParameterReading(val value: Int?, val caption: String, val fromDevice: Boolean)

/** A command acknowledgement is retained as fallback, never labelled as a device readback. */
internal fun parameterReading(device: DeviceParam?, confirmed: Int?, deviceOffset: Int = 0): ParameterReading = when {
    device != null -> ParameterReading(device.value + deviceOffset,
        "琴上回读 · " + when (device.src) { 0 -> "实体"; 1 -> "手机"; 2 -> "系统"; else -> "来源未知" }, true)
    confirmed != null -> ParameterReading(confirmed, "手机已确认 · 尚无设备回读", false)
    else -> ParameterReading(null, "尚未读取", false)
}

internal fun AppState.reading(id: Int, command: String, deviceOffset: Int = 0) =
    parameterReading(deviceParams[id], confirmed[command], deviceOffset)
