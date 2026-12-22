package io.github.d0tahmed.vaultx

import android.content.Context
import android.content.pm.ApplicationInfo
import android.os.Build
import android.os.Debug
import java.io.File

/**
 * Looks for signs that the phone's own protections are weakened.
 *
 * This informs the owner; it does not guard the vault. Anyone able to patch
 * the app can make this return nothing, which is why no key depends on it.
 */
internal object Hazards {

    fun find(context: Context): List<String> = buildList {
        val debuggable =
            context.applicationInfo.flags and ApplicationInfo.FLAG_DEBUGGABLE != 0
        if (hasSuperuser()) add("rooted")
        if (!debuggable && (Debug.isDebuggerConnected() || isTraced())) add("debugger")
        if (hasForeignCode()) add("hooked")
        if (isEmulator()) add("emulator")
    }

    private fun hasSuperuser(): Boolean =
        (System.getenv("PATH").orEmpty().split(':') + listOf("/sbin", "/system/xbin", "/su/bin"))
            .any { File(it, "su").exists() }

    private fun isTraced(): Boolean = lines("/proc/self/status")
        .firstOrNull { it.startsWith("TracerPid:") }
        ?.substringAfter(':')?.trim()
        ?.let { it != "0" } ?: false

    private fun hasForeignCode(): Boolean {
        val names = listOf("frida", "xposed", "lspatch", "lspd", "substrate")
        return lines("/proc/self/maps").any { line ->
            names.any { line.contains(it, ignoreCase = true) }
        }
    }

    private fun isEmulator(): Boolean =
        Build.HARDWARE in setOf("goldfish", "ranchu") || Build.PRODUCT.startsWith("sdk_")

    private fun lines(path: String): List<String> =
        runCatching { File(path).readLines() }.getOrDefault(emptyList())
}
