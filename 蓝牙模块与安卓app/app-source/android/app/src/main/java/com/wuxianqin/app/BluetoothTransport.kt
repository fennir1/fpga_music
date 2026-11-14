package com.wuxianqin.app

import android.annotation.SuppressLint
import android.bluetooth.BluetoothDevice
import android.bluetooth.BluetoothSocket
import java.util.UUID
import kotlinx.coroutines.Dispatchers
import kotlinx.coroutines.withContext

/** Only bonded Classic Bluetooth SPP devices. UART baud rate is configured on HC-05, not here. */
@SuppressLint("MissingPermission") // The UI requests CONNECT; all calls also handle SecurityException.
class BluetoothTransport(device: BluetoothDevice) : LineTransport {
    private val socket: BluetoothSocket = device.createRfcommSocketToServiceRecord(
        UUID.fromString("00001101-0000-1000-8000-00805F9B34FB")
    )
    private val framer = LineFramer()
    private val bytes = ByteArray(512)
    private var length = 0
    private var offset = 0

    suspend fun connect() = withContext(Dispatchers.IO) { socket.connect() }

    override suspend fun readLine(): String? = withContext(Dispatchers.IO) {
        while (true) {
            if (offset >= length) {
                length = socket.inputStream.read(bytes)
                offset = 0
                if (length < 0) return@withContext null
                if (length == 0) continue
            }
            framer.accept(bytes[offset++].toInt() and 255)?.let { return@withContext it }
        }
        @Suppress("UNREACHABLE_CODE")
        null
    }

    override suspend fun writeLine(line: String) = withContext(Dispatchers.IO) {
        socket.outputStream.write(line.toByteArray(Charsets.US_ASCII))
        socket.outputStream.flush()
    }

    override fun close() { socket.close() }
}
