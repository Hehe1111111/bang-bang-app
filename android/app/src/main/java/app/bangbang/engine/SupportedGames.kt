package app.bangbang.engine

/**
 * Every Mobile Legends build the app may touch. Kept apart from [GameEngine]
 * because the Shizuku process reads it too and needs nothing else from there.
 */
object SupportedGames {
    val packages = listOf(
        "com.mobile.legends", "com.vng.mlbbvn", "com.mobilelegends.hwag",
        "com.mobilelegends.mi", "com.hhgame.mlbbvn", "com.mobile.legends.usa",
        "com.mobile.legends.lite", "com.mobile.legends.beta", "com.moonton.mlbb.cn",
        "com.mobile.Legends.am", "com.mobile.legends.ft", "com.mobile.legends.bil",
        "com.mobiin.gp"
    )
}
