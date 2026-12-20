package app.bangbang.shizuku;

import app.bangbang.shizuku.IUnzipCallback;

interface IUnzipService {
    void unzip(String source, String target, IUnzipCallback callback) = 1;
    boolean deleteFolder(String path) = 2;
    int getUid() = 3;
    /** Proves the service can create, read back and delete a file below [dir]. */
    boolean probe(String dir) = 4;
    /** True while any process of [pkg] is alive. */
    boolean isRunning(String pkg) = 5;
    /** Force-stops [pkg] and waits; true once no process is left. */
    boolean stopApp(String pkg) = 6;
    /** Copies srcs[i] to dsts[i] (parents created, overwrite); false where the source is missing. */
    boolean[] copyFiles(in String[] srcs, in String[] dsts) = 7;
    /** Size and CRC of each game file; empty when missing. */
    String[] fileFingerprints(in String[] paths) = 8;
    /** Transaction code reserved by Shizuku for tearing a user service down. */
    void destroy() = 16777114;
}
