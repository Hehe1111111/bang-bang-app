package app.bangbang.engine

import java.io.ByteArrayOutputStream
import java.io.DataOutputStream
import java.io.File
import java.nio.ByteBuffer
import java.util.zip.CRC32
import org.junit.Assert.assertArrayEquals
import org.junit.Assert.assertEquals
import org.junit.Assert.assertFalse
import org.junit.Assert.assertThrows
import org.junit.Assert.assertTrue
import org.junit.Rule
import org.junit.Test
import org.junit.rules.TemporaryFolder

class UnityFsPatchTest {
    @get:Rule val temporary = TemporaryFolder()

    @Test fun rebuildsTwoRunsAgainstTheSameOriginalForBothHeaderVersions() {
        val original = "abcdabcdabcdHELLO".toByteArray()
        for (version in 6..7) {
            val input = temporary.newFile()
            val output = temporary.newFile()
            input.writeBytes(bundle(version, atEnd = version == 7))
            val runs = listOf(
                UnityFsPatch.Run(1, crc("abcd"), "abcd".toByteArray(), "ABCD".toByteArray()),
                UnityFsPatch.Run(10, crc("cdHEL"), "cdHEL".toByteArray(), "12345".toByteArray()),
                UnityFsPatch.Run(2, crc("bad!"), "bad!".toByteArray(), byteArrayOf(0, 0, 0, 0))
            )
            assertTrue(UnityFsPatch.rewrite(input, output, runs))
            assertEquals(version, ByteBuffer.wrap(output.readBytes()).getInt(8))
            assertArrayEquals("ABCDabcdab12345LO".toByteArray(), output.readBytes().takeLast(original.size).toByteArray())
            val second = temporary.newFile()
            assertTrue(UnityFsPatch.rewrite(output, second, listOf(
                UnityFsPatch.Run(0, crc("ABCD"), "ABCD".toByteArray(), "abcd".toByteArray())
            )))
            assertArrayEquals("abcdabcdab12345LO".toByteArray(), second.readBytes().takeLast(original.size).toByteArray())
        }
    }

    @Test fun skipsMissingRunsAndRejectsUnsupportedCompressionWithoutWriting() {
        val input = temporary.newFile().apply { writeBytes(bundle(7, atEnd = true)) }
        val output = temporary.newFile().apply { writeText("untouched") }
        val run = UnityFsPatch.Run(0, crc("missing"), "missing".toByteArray(), ByteArray(7))
        assertFalse(UnityFsPatch.rewrite(input, output, listOf(run)))
        input.writeBytes(bundle(7, atEnd = true, blockFlags = 1))
        assertThrows(IllegalStateException::class.java) {
            UnityFsPatch.rewrite(input, output, listOf(run))
        }
        assertEquals("untouched", output.readText())
    }

    private fun crc(text: String) = CRC32().apply { update(text.toByteArray()) }.value

    private fun bundle(version: Int, atEnd: Boolean, blockFlags: Int = 2): ByteArray {
        // Four literal bytes, an overlapping eight-byte match, then five literals.
        val compressed = byteArrayOf(0x44, 97, 98, 99, 100, 4, 0, 0x50, 72, 69, 76, 76, 79)
        val plain = bytes {
            write(ByteArray(16))
            writeInt(1)
            writeInt(17)
            writeInt(compressed.size)
            writeShort(blockFlags)
            writeInt(1)
            writeLong(0)
            writeLong(17)
            writeInt(0)
            writeBytes("atlas\u0000")
        }
        // LZ4 literal-only blocksInfo exercises a second compression flag.
        val info = byteArrayOf(0xf0.toByte(), (plain.size - 15).toByte()) + plain
        val start = "UnityFS\u0000".length + 4 + "5.x.x\u0000".length + "2022.3.0f1\u0000".length + 20
        val headerEnd = if (version == 7) (start + 15) and -16 else start
        val dataStart = if (atEnd) headerEnd else headerEnd + info.size
        return bytes {
            writeBytes("UnityFS\u0000")
            writeInt(version)
            writeBytes("5.x.x\u0000")
            writeBytes("2022.3.0f1\u0000")
            writeLong((dataStart + compressed.size + if (atEnd) info.size else 0).toLong())
            writeInt(info.size)
            writeInt(plain.size)
            writeInt(if (atEnd) 0x2c3 else 0x43)
            write(ByteArray(headerEnd - start))
            if (!atEnd) write(info)
            write(compressed)
            if (atEnd) write(info)
        }
    }

    private fun bytes(write: DataOutputStream.() -> Unit): ByteArray {
        val bytes = ByteArrayOutputStream()
        DataOutputStream(bytes).use(write)
        return bytes.toByteArray()
    }
}
