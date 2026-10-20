import Darwin
import Foundation

// ═══════════════════════════════════════════════════════════════════════════════
// Перезапуск программы после обновления.
//
// Две копии одновременно работать не должны (двойные записи журнала, двойные применения раскладки), поэтому новая
// открывается только после выхода старой: отдельный помощник ждёт, пока процесс этой копии исчезнет, и открывает пакет
// с того же места.
//   • Своя сессия (`SETSID`), ни одного нашего дескриптора (`CLOEXEC_DEFAULT`), ввод и вывод — в /dev/null.
//   • Внешний sh сразу уходит (помощник — в фоне) и забирается здесь же: зомби не остаётся.
//   • Не дождались выхода за срок — ничего не открываем (иначе оживёт зависшая копия). Выход занял дольше 5 с —
//     открываем в фоне (`-g`): человек мог уже уйти в другое окно.
//
// Перенесено из DeskOS (`LimitsCore/Process/Relaunch.swift`, коммит 0e5337c); `ProcessRunner` заменён своей мелочью.
// ═══════════════════════════════════════════════════════════════════════════════

/// Почему помощник перезапуска не запустился.
public enum RelaunchError: Error, Sendable, Equatable {
    case notFound
    case failed(Int32)
}

public enum Relaunch {
    /// Ждать выхода не дольше минуты (шаг 0,2 с).
    public static let defaultTicks = 300

    /// Короткий путь поиска программ для помощника.
    static let safePath = "/usr/bin:/bin:/usr/sbin:/sbin"

    /// `$1` — PID, `$2` — путь пакета, `$3` — сколько шагов ждать, `$4` — чем открывать.
    static let script = """
    ( n=0
      while /bin/kill -0 "$1" 2>/dev/null; do n=$((n+1)); [ "$n" -ge "$3" ] && exit 0; /bin/sleep 0.2; done
      /bin/sleep 0.5
      if [ "$n" -le 25 ]; then exec "$4" "$2"; else exec "$4" -g "$2"; fi ) </dev/null >/dev/null 2>&1 &
    """

    /// Аргументы помощника: путь пакета (с кириллицей и пробелом) — отдельным аргументом, не в тексте скрипта.
    public static func arguments(pid: Int32, bundle: String, ticks: Int = defaultTicks, opener: String = "/usr/bin/open") -> [String] {
        ["/bin/sh", "-c", script, "monitor-relaunch", String(pid), bundle, String(ticks), opener]
    }

    /// Запустить помощника. Не вышло — ошибка, и программе закрываться нельзя: иначе она просто исчезнет.
    public static func start(
        bundle: String,
        pid: Int32 = getpid(),
        ticks: Int = defaultTicks,
        opener: String = "/usr/bin/open"
    ) throws(RelaunchError) {
        let argv = arguments(pid: pid, bundle: bundle, ticks: ticks, opener: opener)
        var fileActions: posix_spawn_file_actions_t?
        posix_spawn_file_actions_init(&fileActions)
        defer { posix_spawn_file_actions_destroy(&fileActions) }
        var attributes: posix_spawnattr_t?
        posix_spawnattr_init(&attributes)
        defer { posix_spawnattr_destroy(&attributes) }

        var setup: Int32 = 0
        setup |= posix_spawn_file_actions_addopen(&fileActions, 0, "/dev/null", O_RDONLY, 0)
        setup |= posix_spawn_file_actions_addopen(&fileActions, 1, "/dev/null", O_WRONLY, 0)
        setup |= posix_spawn_file_actions_addopen(&fileActions, 2, "/dev/null", O_WRONLY, 0)
        setup |= posix_spawnattr_setflags(&attributes, Int16(truncatingIfNeeded: POSIX_SPAWN_SETSID | POSIX_SPAWN_CLOEXEC_DEFAULT))
        guard setup == 0 else { throw .failed(EINVAL) }

        var child: pid_t = 0
        let result = withCStringArray(argv) { argvPointers in
            withCStringArray(["PATH=\(safePath)"]) { envPointers in
                posix_spawn(&child, "/bin/sh", &fileActions, &attributes, argvPointers, envPointers)
            }
        }
        guard result == 0 else {
            throw result == ENOENT ? .notFound : .failed(result)
        }
        var status: Int32 = 0
        while waitpid(child, &status, 0) < 0, errno == EINTR {}
    }

    /// Массив строк C с завершающим `nil` на время вызова.
    private static func withCStringArray<Result>(
        _ strings: [String],
        _ body: (UnsafePointer<UnsafeMutablePointer<CChar>?>) -> Result
    ) -> Result {
        var pointers: [UnsafeMutablePointer<CChar>?] = strings.map { strdup($0) }
        pointers.append(nil)
        defer {
            for pointer in pointers { free(pointer) }
        }
        return pointers.withUnsafeBufferPointer { body($0.baseAddress!) }
    }
}
