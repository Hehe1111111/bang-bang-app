package app.bangbang.engine

import java.io.ByteArrayOutputStream
import java.io.DataOutputStream
import java.io.File
import java.io.RandomAccessFile
import java.nio.ByteBuffer
import java.nio.charset.StandardCharsets
import java.util.zip.CRC32

internal object UnityFsPatch {
    private const val MAX_DATA = 128 * 1024 * 1024
    private const val MAX_INFO = 8 * 1024 * 1024
    private const val BLOCK_SIZE = 128 * 1024

    data class Run(val offset: Int, val crc: Long, val probe: ByteArray, val data: ByteArray)
    private data class Block(val size: Int, val packed: Int, val flags: Int)

    /** Returns false when no run matched. Leaves [output] untouched on invalid input. */
    fun rewrite(input: File, output: File, runs: List<Run>): Boolean {
        RandomAccessFile(input, "r").use { file ->
            fun string(): ByteArray {
                val out = ByteArrayOutputStream()
                while (out.size() < 1024) {
                    val value = file.readUnsignedByte()
                    out.write(value)
                    if (value == 0) return out.toByteArray()
                }
                error("Unterminated UnityFS header string")
            }

            val signature = string()
            require(signature.contentEquals("UnityFS\u0000".toByteArray(StandardCharsets.US_ASCII)))
            val version = file.readInt()
            require(version == 6 || version == 7)
            val engine = string()
            val revision = string()
            val bundleSize = file.readLong()
            require(bundleSize == file.length())
            val packedInfo = file.readInt()
            val infoSize = file.readInt()
            val flags = file.readInt()
            require(flags and 0x40 != 0 && flags and 0x2ff.inv() == 0)
            require(packedInfo in 1..MAX_INFO && infoSize in 1..MAX_INFO)
            if (version == 7) file.seek(aligned(file.filePointer))
            val headerEnd = file.filePointer
            val atEnd = flags and 0x80 != 0
            val infoStart = if (atEnd) bundleSize - packedInfo else headerEnd
            require(infoStart >= headerEnd && infoStart <= bundleSize - packedInfo)
            file.seek(infoStart)
            val info = ByteBuffer.wrap(decompress(file.bytes(packedInfo), infoSize, flags))
            info.position(16)
            val count = info.int
            require(count in 0..info.remaining() / 10)
            val blocks = List(count) { Block(info.int, info.int, info.short.toInt()) }
            val total = blocks.sumOf { it.size.toLong() }
            require(total in 0..MAX_DATA.toLong())
            val nodes = ByteArray(info.remaining()).also { info.get(it) }
            validateNodes(nodes, total)

            var start = if (atEnd) headerEnd else file.filePointer
            if (flags and 0x200 != 0) start = aligned(start)
            val dataEnd = if (atEnd) infoStart else bundleSize
            require(start <= dataEnd)
            file.seek(start)
            val data = ByteArray(total.toInt())
            var position = 0
            for (block in blocks) {
                require(block.size in 0..data.size - position)
                require(block.packed in 0..MAX_DATA && block.packed <= dataEnd - file.filePointer)
                decompress(file.bytes(block.packed), block.size, block.flags)
                    .copyInto(data, position)
                position += block.size
            }

            val matches = runs.mapNotNull { run ->
                val offset = locate(data, run)
                if (offset == null) null else offset to run.data
            }
            if (matches.isEmpty()) return false
            for ((offset, replacement) in matches) replacement.copyInto(data, offset)

            val blockCount = (data.size + BLOCK_SIZE - 1) / BLOCK_SIZE
            val newInfoSize = 20 + 10 * blockCount + nodes.size
            val dataStart = if (flags and 0x200 != 0) {
                aligned(headerEnd + newInfoSize)
            } else {
                headerEnd + newInfoSize
            }
            DataOutputStream(output.outputStream().buffered()).use { out ->
                out.write(signature)
                out.writeInt(version)
                out.write(engine)
                out.write(revision)
                out.writeLong(dataStart + data.size)
                out.writeInt(newInfoSize)
                out.writeInt(newInfoSize)
                out.writeInt(flags and 0x240)
                out.write(ByteArray((headerEnd - out.size()).toInt()))
                out.write(ByteArray(16))
                out.writeInt(blockCount)
                repeat(blockCount) { block ->
                    val size = minOf(BLOCK_SIZE, data.size - block * BLOCK_SIZE)
                    out.writeInt(size)
                    out.writeInt(size)
                    out.writeShort(0)
                }
                out.write(nodes)
                out.write(ByteArray((dataStart - out.size()).toInt()))
                out.write(data)
            }
            return true
        }
    }

    private fun validateNodes(nodes: ByteArray, total: Long) {
        val info = ByteBuffer.wrap(nodes)
        val count = info.int
        require(count in 0..info.remaining() / 21)
        repeat(count) {
            val offset = info.long
            val size = info.long
            require(offset in 0..total && size in 0..total - offset)
            info.int
            while (info.get() != 0.toByte()) Unit
        }
    }

    private fun locate(data: ByteArray, run: Run): Int? {
        val size = run.data.size
        if (size == 0 || size > data.size || run.crc !in 0..0xffffffffL) return null
        val last = data.size - size
        fun matches(offset: Int) = CRC32().apply { update(data, offset, size) }.value == run.crc
        if (run.offset in 0..last && matches(run.offset)) return run.offset
        if (run.probe.size != minOf(size, 64)) return null

        // KMP keeps the probe scan linear even for repeated bytes.
        val probe = run.probe
        val prefix = IntArray(probe.size)
        var length = 0
        for (i in 1 until probe.size) {
            while (length > 0 && probe[i] != probe[length]) length = prefix[length - 1]
            if (probe[i] == probe[length]) length++
            prefix[i] = length
        }
        length = 0
        for (i in 0 until last + probe.size) {
            while (length > 0 && data[i] != probe[length]) length = prefix[length - 1]
            if (data[i] == probe[length]) length++
            if (length == probe.size) {
                val offset = i + 1 - length
                if (matches(offset)) return offset
                length = prefix[length - 1]
            }
        }
        return null
    }

    private fun aligned(position: Long) = (position + 15) and -16L

    private fun RandomAccessFile.bytes(size: Int) = ByteArray(size).also { readFully(it) }

    private fun decompress(source: ByteArray, size: Int, flags: Int): ByteArray {
        when (flags and 0x3f) {
            0 -> return source.also { require(it.size == size) }
            2, 3 -> Unit
            else -> error("Unsupported UnityFS compression")
        }

        val output = ByteArray(size)
        var read = 0
        var written = 0
        fun byte(): Int {
            require(read < source.size) { "Truncated LZ4 sequence" }
            return source[read++].toInt() and 255
        }
        fun length(nibble: Int): Int {
            var length = nibble
            if (nibble == 15) {
                do {
                    val extension = byte()
                    length += extension
                    require(length <= size)
                } while (extension == 255)
            }
            return length
        }
        while (read < source.size) {
            val token = byte()
            val literals = length(token shr 4)
            require(literals <= source.size - read && literals <= size - written)
            source.copyInto(output, written, read, read + literals)
            read += literals
            written += literals
            if (read == source.size) break
            val offset = byte() or (byte() shl 8)
            require(offset in 1..written)
            val match = length(token and 15) + 4
            require(match <= size - written)
            repeat(match) {
                output[written] = output[written - offset]
                written++
            }
        }
        require(written == size) { "Incorrect LZ4 output size" }
        return output
    }
}
