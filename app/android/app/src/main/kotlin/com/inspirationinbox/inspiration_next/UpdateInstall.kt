package com.inspirationinbox.inspiration_next

import android.content.Context
import android.content.Intent
import android.content.pm.PackageInfo
import android.content.pm.PackageManager
import android.net.Uri
import android.os.Build
import androidx.core.content.FileProvider
import java.io.File
import java.security.MessageDigest

/**
 * Hands a downloaded update to the system installer (issue 14, Android half).
 * The Dart side downloads and checks SHA-256; this side only accepts an APK in
 * the app's private `updates` folder whose package name and signing
 * certificates match the running app. Android itself refuses a different signer
 * too, but checking first gives a clear message and never shows a doomed prompt.
 */
internal object UpdateInstall {
    private const val apkType = "application/vnd.android.package-archive"
    private const val grantRead = 0x00000001 // Intent.FLAG_GRANT_READ_URI_PERMISSION
    private const val newTask = 0x10000000 // Intent.FLAG_ACTIVITY_NEW_TASK

    data class Archive(val packageName: String, val signers: Set<String>)

    sealed class Plan {
        data class Install(val file: File, val authority: String, val action: String,
                           val mimeType: String, val flags: Int) : Plan()
        data class Settings(val action: String, val data: String, val flags: Int) : Plan()
        data class Rejected(val reason: String) : Plan()
    }

    /** Pure decision, tested on the JVM. [readArchive] parses the APK (null if it is not one). */
    fun plan(path: String, files: File, cache: File, self: Archive, canInstall: Boolean,
             external: File? = null, readArchive: (File) -> Archive?): Plan {
        val file = File(path)
        if (!file.isAbsolute) return Plan.Rejected("invalid")
        val real = runCatching { file.canonicalFile }.getOrNull() ?: return Plan.Rejected("invalid")
        val folders = listOfNotNull(files, cache, external).map { File(it, "updates").canonicalFile }
        if (real.parentFile !in folders || !real.isFile || !real.name.endsWith(".apk")) {
            return Plan.Rejected("invalid")
        }
        val archive = runCatching { readArchive(real) }.getOrNull() ?: return Plan.Rejected("invalid")
        if (archive.packageName != self.packageName) return Plan.Rejected("package")
        if (archive.signers.isEmpty() || archive.signers != self.signers) return Plan.Rejected("signature")
        if (!canInstall) {
            return Plan.Settings("android.settings.MANAGE_UNKNOWN_APP_SOURCES", "package:${self.packageName}", newTask)
        }
        return Plan.Install(real, "${self.packageName}.updates", "android.intent.action.VIEW", apkType,
            grantRead or newTask)
    }

    /** Parse the APK and compare packages and signatures off the UI thread. */
    fun prepare(context: Context, path: String): Plan {
        val pm = context.packageManager
        val self = signers(pm.getPackageInfo(context.packageName, signingFlags()))
            ?: throw IllegalArgumentException("signature")
        val canInstall = Build.VERSION.SDK_INT < 26 || pm.canRequestPackageInstalls()
        return plan(path, context.filesDir, context.cacheDir, self, canInstall, context.getExternalFilesDir(null)) {
            @Suppress("DEPRECATION")
            pm.getPackageArchiveInfo(it.path, signingFlags())?.let(::signers)
        }
    }

    /** Only the foreground activity launches the platform permission UI or installer. */
    fun launch(context: Context, plan: Plan): String {
        return when (plan) {
            is Plan.Install -> {
                val uri = FileProvider.getUriForFile(context, plan.authority, plan.file)
                context.startActivity(Intent(plan.action).setDataAndType(uri, plan.mimeType).addFlags(plan.flags))
                "installer"
            }
            is Plan.Settings -> {
                context.startActivity(Intent(plan.action, Uri.parse(plan.data)).addFlags(plan.flags))
                "settings"
            }
            is Plan.Rejected -> throw IllegalArgumentException(plan.reason)
        }
    }

    @Suppress("DEPRECATION")
    private fun signingFlags() =
        if (Build.VERSION.SDK_INT >= 28) PackageManager.GET_SIGNING_CERTIFICATES else PackageManager.GET_SIGNATURES

    @Suppress("DEPRECATION")
    private fun signers(info: PackageInfo): Archive? {
        val name = info.packageName ?: return null
        val certificates = if (Build.VERSION.SDK_INT >= 28) {
            val signing = info.signingInfo ?: return null
            if (signing.hasMultipleSigners()) signing.apkContentsSigners else signing.signingCertificateHistory
                ?.takeLast(1)?.toTypedArray()
        } else info.signatures
        val digests = certificates.orEmpty().map { sig ->
            MessageDigest.getInstance("SHA-256").digest(sig.toByteArray()).joinToString("") { "%02x".format(it) }
        }.toSet()
        return Archive(name, digests)
    }
}
