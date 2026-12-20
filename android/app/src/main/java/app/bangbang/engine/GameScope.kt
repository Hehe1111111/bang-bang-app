package app.bangbang.engine

/**
 * The only folders the app may copy or delete in. It holds all-files access
 * (or Shizuku), so a bad path from a package or a saved list must stop here.
 * Kept apart from [GameEngine] because the Shizuku process reads it too.
 */
object GameScope {
    private val STORAGE = "(/storage/emulated/[0-9]+|/sdcard)/Android/data/"
    private val GAMES = SupportedGames.packages.joinToString("|") { Regex.escape(it) }

    private val game = Regex(
        "($STORAGE($GAMES)|/data/(data|user/[0-9]+)/($GAMES))/files/dragon2017(/.*)?"
    )
    private val backups = Regex("${STORAGE}app\\.bangbang/files/bb_originals/.+")

    private val staging = Regex("${STORAGE}app\\.bangbang/files/bb_skin_stage/.+")

    fun requireStage(path: String) =
        require(plain(path) && staging.matches(path)) { "Outside the skin staging folder: $path" }

    private fun plain(path: String) = path.split('/').none { it == ".." || it == "." }

    fun requireGame(path: String) =
        require(plain(path) && game.matches(path)) { "Outside the game folder: $path" }

    fun requireGameOrBackup(path: String) =
        require(plain(path) && (game.matches(path) || backups.matches(path) || staging.matches(path))) {
            "Outside the game, backup and staging folders: $path"
        }
}
