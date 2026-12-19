package com.inspirationinbox.inspiration_next

import java.io.File
import java.nio.file.Files
import org.junit.After
import org.junit.Assert.assertEquals
import org.junit.Test

class UpdateInstallTest {
    private val sandbox: File = Files.createTempDirectory("update").toFile()
    private val files = File(sandbox, "files").apply { mkdirs() }
    private val cache = File(sandbox, "cache").apply { mkdirs() }
    private val me = UpdateInstall.Archive("com.inspirationinbox.inspiration_next", setOf("aa11"))

    @After fun cleanUp() { sandbox.deleteRecursively() }

    private fun apk(dir: File, name: String = "灵感库-0.3.1.apk"): File =
        File(dir, "updates/$name").apply { parentFile!!.mkdirs(); writeBytes(byteArrayOf(0x50, 0x4b, 3, 4)) }

    private fun plan(path: String, canInstall: Boolean = true, archive: UpdateInstall.Archive? = me) =
        UpdateInstall.plan(path, files, cache, me, canInstall) { archive }

    @Test fun sameAppSameSignerOpensTheSystemInstallerThroughFileProvider() {
        val file = apk(files)
        val plan = plan(file.path) as UpdateInstall.Plan.Install
        assertEquals("android.intent.action.VIEW", plan.action)
        assertEquals("application/vnd.android.package-archive", plan.mimeType)
        assertEquals("com.inspirationinbox.inspiration_next.updates", plan.authority)
        assertEquals(file.canonicalFile, plan.file)
        // Read grant for the installer only; new task because the channel may be called from any context.
        assertEquals(0x00000001 or 0x10000000, plan.flags)
        assertEquals(UpdateInstall.Plan.Install::class, plan(apk(cache).path)::class)
    }

    @Test fun withoutInstallPermissionOpensTheUnknownSourcesPageForThisApp() {
        val plan = plan(apk(files).path, canInstall = false) as UpdateInstall.Plan.Settings
        assertEquals("android.settings.MANAGE_UNKNOWN_APP_SOURCES", plan.action)
        assertEquals("package:com.inspirationinbox.inspiration_next", plan.data)
        assertEquals(0x10000000, plan.flags)
    }

    @Test fun refusesFilesOutsideThePrivateUpdatesFolder() {
        val outside = File(sandbox, "elsewhere/x.apk").apply { parentFile!!.mkdirs(); writeText("x") }
        val loose = File(files, "x.apk").apply { writeText("x") }
        apk(files)
        for (path in listOf(outside.path, loose.path, "${files.path}/updates/../../elsewhere/x.apk",
            "${files.path}/updates/missing.apk", "relative/updates/x.apk", "")) {
            assertEquals(path, UpdateInstall.Plan.Rejected("invalid"), plan(path))
        }
    }

    @Test fun refusesASymlinkThatLeavesThePrivateFolder() {
        val outside = File(sandbox, "elsewhere/x.apk").apply { parentFile!!.mkdirs(); writeText("x") }
        val link = File(files, "updates/link.apk").apply { parentFile!!.mkdirs() }
        Files.createSymbolicLink(link.toPath(), outside.toPath())
        assertEquals(UpdateInstall.Plan.Rejected("invalid"), plan(link.path))
    }

    @Test fun refusesNonApkFiles() {
        assertEquals(UpdateInstall.Plan.Rejected("invalid"), plan(apk(files, "update.zip").path))
        assertEquals(UpdateInstall.Plan.Rejected("invalid"), plan(apk(files).path, archive = null))
    }

    @Test fun refusesAnotherAppOrAnotherSigner() {
        val file = apk(files)
        assertEquals(UpdateInstall.Plan.Rejected("package"),
            plan(file.path, archive = UpdateInstall.Archive("com.example.other", me.signers)))
        assertEquals(UpdateInstall.Plan.Rejected("signature"),
            plan(file.path, archive = UpdateInstall.Archive(me.packageName, setOf("bb22"))))
        assertEquals(UpdateInstall.Plan.Rejected("signature"),
            plan(file.path, archive = UpdateInstall.Archive(me.packageName, emptySet())))
    }

    @Test fun checksTheArchiveBeforeAskingForPermission() {
        val file = apk(files)
        assertEquals(UpdateInstall.Plan.Rejected("signature"),
            plan(file.path, canInstall = false, archive = UpdateInstall.Archive(me.packageName, setOf("bb22"))))
    }
}
