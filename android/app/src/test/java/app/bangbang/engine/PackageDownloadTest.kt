package app.bangbang.engine

import java.io.IOException
import java.security.MessageDigest
import okhttp3.OkHttpClient
import okhttp3.mockwebserver.MockResponse
import okhttp3.mockwebserver.MockWebServer
import okhttp3.mockwebserver.SocketPolicy
import okio.Buffer
import org.junit.Assert.assertArrayEquals
import org.junit.Assert.assertEquals
import org.junit.Assert.assertFalse
import org.junit.Assert.assertThrows
import org.junit.Rule
import org.junit.Test
import org.junit.rules.TemporaryFolder

class PackageDownloadTest {
    @get:Rule val temporary = TemporaryFolder()

    @Test fun interruptedDownloadResumesAndValidatesTheWholeFile() {
        val data = ByteArray(24_000) { (it % 251).toByte() }
        data[0] = 0x50
        data[1] = 0x4b
        val split = data.size / 2
        MockWebServer().use { server ->
            server.enqueue(MockResponse()
                .addHeader("ETag", "\"skin-v1\"")
                .setBody(Buffer().write(data))
                .setSocketPolicy(SocketPolicy.DISCONNECT_DURING_RESPONSE_BODY))
            server.enqueue(MockResponse().setResponseCode(404))
            server.enqueue(MockResponse()
                .setResponseCode(206)
                .addHeader("ETag", "\"skin-v1\"")
                .addHeader("Content-Range", "bytes $split-${data.lastIndex}/${data.size}")
                .setBody(Buffer().write(data, split, data.size - split)))

            val url = server.url("/skin").toString()
            val target = temporary.newFolder().resolve("skin.zip")
            val sha = MessageDigest.getInstance("SHA-1").apply {
                update("blob ${data.size}\u0000".toByteArray())
                update(data)
            }.digest().joinToString("") { "%02x".format(it) }
            val downloader = PackageDownload(OkHttpClient())
            assertThrows(IOException::class.java) {
                downloader.fetch(url, target, data.size.toLong(), sha)
            }
            assertFalse(target.exists())
            fun parts() = target.parentFile!!.listFiles()!!.filter { it.name.endsWith(".part") }
            assertEquals(split.toLong(), parts().single().length())
            // Another source that fails must leave this partial file alone.
            assertThrows(IllegalStateException::class.java) {
                downloader.fetch(server.url("/other").toString(), target, data.size.toLong(), sha)
            }
            assertEquals(split.toLong(), parts().single().length())
            downloader.fetch(url, target, data.size.toLong(), sha)
            downloader.fetch(url, target, data.size.toLong(), sha)
            assertEquals(3, server.requestCount)
            server.takeRequest()
            server.takeRequest()
            val resumed = server.takeRequest()
            assertEquals("bytes=$split-", resumed.getHeader("Range"))
            assertEquals("\"skin-v1\"", resumed.getHeader("If-Range"))
            assertArrayEquals(data, target.readBytes())
            assertEquals(emptyList<java.io.File>(), parts())
        }
    }
}
