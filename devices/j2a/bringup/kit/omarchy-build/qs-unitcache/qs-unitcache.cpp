// SPDX-License-Identifier: MIT
// qs-unitcache: ahead-of-time compiled QML for Quickshell's own files.
//
// Quickshell loads a config's files as qs:@/qs/<path> URLs, and Qt's disk cache keeps only local files ("File has
// to be a local file."), so on the iPad3,3 every shell start compiled the same 111 files again: about 8 s of the
// QML loader thread's CPU on a Cortex-A9. Qt also asks every registered unit-cache hook for any URL before it
// compiles, which is how qmlcachegen's own loaders work; this library is one such hook. Preloaded into qs only
// (LD_PRELOAD in labwc's autostart), it answers qs:@/qs/<path> and file://QS_UNITCACHE_SRC/<path> with
// QS_UNITCACHE_DIR/<path>c (made by
// qmlcachegen --only-bytecode from QS_UNITCACHE_SRC/<path> when the image is built, given the source's mtime),
// mapped read-only and kept for the life of the process. A compiled file whose mtime is not its source's (a file
// changed since, say on the RAM overlay) is not used: Qt compiles that one as before. It also takes itself out of LD_PRELOAD at once, so
// nothing qs starts inherits it.
#include <QtQml/qqmlprivate.h>
#include <QtCore/QByteArray>
#include <QtCore/QHash>
#include <QtCore/QMutex>
#include <QtCore/QUrl>

#include <cstdlib>
#include <cstring>
#include <fcntl.h>
#include <sys/mman.h>
#include <sys/stat.h>
#include <unistd.h>

namespace {

QByteArray g_src, g_dir;
QMutex g_lock;
QHash<QByteArray, const QQmlPrivate::CachedQmlUnit *> g_units; // nullptr: looked up, not usable
int g_served = 0, g_skipped = 0;
const bool g_verbose = qEnvironmentVariableIsSet("QS_UNITCACHE_VERBOSE");

const QQmlPrivate::CachedQmlUnit *load(const QByteArray &rel)
{
    const QByteArray src = g_src + '/' + rel, bin = g_dir + '/' + rel + 'c';
    struct stat ss, bs;
    if (stat(src.constData(), &ss) != 0 || stat(bin.constData(), &bs) != 0)
        return nullptr;
    // Compiled files carry their source's exact mtime (touch -r): any other mtime is a changed source. Not newer
    // than: the iPad's clock is not set, so a file changed on it can be "older" than the image.
    if (bs.st_mtim.tv_sec != ss.st_mtim.tv_sec || bs.st_mtim.tv_nsec != ss.st_mtim.tv_nsec)
        return nullptr;
    if (bs.st_size < 80)
        return nullptr;
    const int fd = open(bin.constData(), O_RDONLY | O_CLOEXEC);
    if (fd < 0)
        return nullptr;
    void *map = mmap(nullptr, bs.st_size, PROT_READ, MAP_PRIVATE, fd, 0);
    close(fd);
    if (map == MAP_FAILED)
        return nullptr;
    const char *p = static_cast<const char *>(map);
    quint32 size, flags;
    memcpy(&size, p + 24, 4);  // Unit::unitSize
    memcpy(&flags, p + 76, 4); // Unit::flags
    // qv4cdata, the whole unit present, and marked static: Qt then never frees or copies it.
    if (memcmp(p, "qv4cdata", 8) != 0 || size != quint32(bs.st_size) || !(flags & 0x2)) {
        munmap(map, bs.st_size);
        return nullptr;
    }
    auto *unit = new QQmlPrivate::CachedQmlUnit{};
    unit->qmlData = reinterpret_cast<const QV4::CompiledData::Unit *>(p);
    unit->aotCompiledFunctions = nullptr;
    return unit;
}

const QQmlPrivate::CachedQmlUnit *lookup(const QUrl &url)
{
    // qs:@/qs/<path>, and the same files as file:// URLs (the shell loads its plugins by path). Both from here:
    // Qt's own disk cache checks a file's imports by their compiled bytes, so a plugin cached against units
    // compiled at run time would be compiled again against these, on every boot of a RAM overlay.
    QByteArray rel;
    if (url.scheme() == QLatin1String("qs")) {
        const QByteArray s = url.toString().toUtf8();
        static const QByteArray prefix("qs:@/qs/");
        if (!s.startsWith(prefix))
            return nullptr;
        rel = s.mid(prefix.size());
    } else if (url.isLocalFile()) {
        const QByteArray path = url.toLocalFile().toUtf8();
        if (!path.startsWith(g_src + '/'))
            return nullptr;
        rel = path.mid(g_src.size() + 1);
    } else {
        return nullptr;
    }
    if (rel.isEmpty() || rel.contains("..") || rel.contains('?') || rel.contains('#'))
        return nullptr;
    QMutexLocker guard(&g_lock);
    auto it = g_units.constFind(rel);
    if (it != g_units.constEnd())
        return it.value();
    const QQmlPrivate::CachedQmlUnit *unit = load(rel);
    g_units.insert(rel, unit);
    unit ? ++g_served : ++g_skipped;
    if (g_verbose)
        fprintf(stderr, "qs-unitcache: %s %s (%d served, %d compiled)\n", unit ? "serve" : "skip ", rel.constData(),
                g_served, g_skipped);
    return unit;
}

__attribute__((constructor)) void init()
{
    // Out of the environment first: what qs starts must not load this.
    if (const char *pre = getenv("LD_PRELOAD")) {
        QByteArray rest;
        for (const QByteArray &part : QByteArray(pre).split(' ')) {
            for (const QByteArray &item : part.split(':')) {
                if (!item.isEmpty() && !item.contains("qs-unitcache"))
                    rest += (rest.isEmpty() ? "" : ":") + item;
            }
        }
        rest.isEmpty() ? unsetenv("LD_PRELOAD") : setenv("LD_PRELOAD", rest.constData(), 1);
    }
    const char *src = getenv("QS_UNITCACHE_SRC"), *dir = getenv("QS_UNITCACHE_DIR");
    if (!src || !dir || !*src || !*dir)
        return;
    g_src = src;
    g_dir = dir;
    unsetenv("QS_UNITCACHE_SRC");
    unsetenv("QS_UNITCACHE_DIR");
    static QQmlPrivate::RegisterQmlUnitCacheHook hook = {0, &lookup};
    QQmlPrivate::qmlregister(QQmlPrivate::QmlUnitCacheHookRegistration, &hook);
}

} // namespace
