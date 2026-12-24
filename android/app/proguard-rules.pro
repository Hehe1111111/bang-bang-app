# Shizuku creates this class by name in a separate process.
-keep class app.bangbang.shizuku.UserService { public <init>(...); }
-keep class app.bangbang.shizuku.IGameFileService { *; }
-keep class app.bangbang.shizuku.IGameFileService$* { *; }

# The Shizuku client AIDL. Without processNameSuffix() R8 could prove that
# UserServiceArgs always throws, and dropped the addUserService transaction
# (code 12) from the release DEX. Keep the whole surface so it cannot recur.
-keep class moe.shizuku.server.** { *; }
-keep class rikka.shizuku.** { *; }
