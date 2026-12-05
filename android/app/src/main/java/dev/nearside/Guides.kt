package dev.nearside

/**
 * The guides on Nearside's website (site/guides/index.html), as the computers' Settings list
 * them (Guide.all in core; a test keeps the two in step). Each id is a section on that page.
 */
object Guides {
    data class Guide(val id: String, val title: String, val summary: String) {
        val url get() = "https://ramiejleh.github.io/Nearside/guides/#$id"
    }

    val all = listOf(
        Guide("xiaomi", "Xiaomi, Redmi and POCO phones", "Two developer switches these phones need before setup."),
        Guide("install-blocked", "If Android blocks installing Nearside", "Play Protect and Advanced Protection, in the simple setup."),
        Guide("not-found", "If your computer can't find the phone", "Wi-Fi, Wireless debugging and networks that keep devices apart."),
        Guide("background", "Keep Nearside running in the background", "So Android doesn't pause it."),
        Guide("setups", "Switch between the simple and full setup", "What each one does, and how to move without pairing again."),
        Guide("report", "Report a problem", "Save the logs and open an issue."),
    )
}
