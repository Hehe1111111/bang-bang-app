package app.bangbang.engine

import java.io.File
import java.util.zip.ZipEntry
import java.util.zip.ZipFile
import java.util.zip.ZipOutputStream
import org.junit.Assert.assertEquals
import org.junit.Assert.assertFalse
import org.junit.Assert.assertThrows
import org.junit.Rule
import org.junit.Test
import org.junit.rules.TemporaryFolder

class SkinArchiveTest {
    @get:Rule
    val temp = TemporaryFolder()

    @Test
    fun returnsOnlyUsableSelectedFilesWrittenByTheArchive() {
        val zip = zipOf(
            "UI/valid.unity3d" to "UnityFSdata",
            "UI/broken.unity3d" to "broken data",
            "UI/empty" to "",
            "UI/skipped" to "not selected",
            PATCH_ENTRY to "{}",
        )
        val stage = temp.newFolder()
        File(stage, "unrelated").writeText("already here")
        val selected = setOf("UI/valid.unity3d", "UI/broken.unity3d", "UI/empty", PATCH_ENTRY)

        val paths = ZipFile(zip).use { extractSkinEntries(it, stage, selected) }

        assertEquals(listOf("UI/valid.unity3d"), paths)
        assertEquals("UnityFSdata", File(stage, paths.single()).readText())
        for (path in listOf("UI/broken.unity3d", "UI/empty", "UI/skipped", PATCH_ENTRY)) {
            assertFalse(File(stage, path).exists())
        }
    }

    @Test
    fun rejectsEntryOutsideStage() {
        val zip = zipOf("../outside" to "forbidden")
        val stage = temp.newFolder()

        assertThrows(SecurityException::class.java) {
            ZipFile(zip).use { extractSkinEntries(it, stage) }
        }
        assertFalse(File(stage.parentFile, "outside").exists())
    }

    private fun zipOf(vararg entries: Pair<String, String>): File {
        val zip = temp.newFile()
        ZipOutputStream(zip.outputStream()).use { archive ->
            for ((name, content) in entries) {
                archive.putNextEntry(ZipEntry(name))
                archive.write(content.toByteArray())
                archive.closeEntry()
            }
        }
        return zip
    }
}
