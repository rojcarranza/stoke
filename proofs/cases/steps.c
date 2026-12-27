// Loaded into the shipped stoke by R7.py, so that a case decides the order in which several processes take their file
// calls on the watcher's two locks. Before each such call the process writes a line that begins with "at" and waits
// for a byte. After the call it writes what came of it. The calls themselves are the kernel's.
//
// A process that would block for the guard says "waits" and asks again at the next byte, so a case sees that it is held
// up without a timer.

#include <errno.h>
#include <fcntl.h>
#include <signal.h>
#include <stdarg.h>
#include <stdio.h>
#include <stdlib.h>
#include <string.h>
#include <sys/file.h>
#include <unistd.h>

static int say_fd = -1, go_fd = -1;
static int guard_fd = -1, lock_fd = -1;
static int holds_guard, holds_lock;

__attribute__((constructor)) static void begin(void) {
    const char *pipes = getenv("STEPS");
    if (pipes == NULL || sscanf(pipes, "%d,%d", &say_fd, &go_fd) != 2) return;
    // What this process starts must neither step nor keep the pipes open.
    fcntl(say_fd, F_SETFD, FD_CLOEXEC);
    fcntl(go_fd, F_SETFD, FD_CLOEXEC);
    unsetenv("STEPS");
    unsetenv("DYLD_INSERT_LIBRARIES");
}

static void say(const char *what, const char *more, size_t length) {
    char line[128];
    int count = snprintf(line, sizeof line, "%s%.*s", what, (int)length, more);
    while (count > 0 && line[count - 1] == '\n') count--;
    line[count] = '\n';
    write(say_fd, line, (size_t)count + 1);
}

static void at(const char *call) {
    char go;
    say("at ", call, strlen(call));
    if (read(go_fd, &go, 1) != 1) _exit(70);
}

static void did(const char *what) { say(what, "", 0); }

static int ends_with(const char *path, const char *end) {
    size_t length = strlen(path), tail = strlen(end);
    return length >= tail && strcmp(path + length - tail, end) == 0;
}

static int step_open(const char *path, int flags, ...) {
    va_list rest;
    va_start(rest, flags);
    int mode = flags & O_CREAT ? va_arg(rest, int) : 0;
    va_end(rest);
    if (say_fd < 0) return open(path, flags, mode);
    int is_lock = ends_with(path, "/watcher.lock");
    // Opening the lock's file and trying the lock are one step.
    if (is_lock) at("lock");
    int fd = open(path, flags, mode);
    if (is_lock) {
        lock_fd = fd;
        holds_lock = 0;
        if (fd < 0) did("finds no file");
    } else if (ends_with(path, "/watcher.lock.guard")) {
        guard_fd = fd;
        holds_guard = 0;
    }
    return fd;
}

static int step_flock(int fd, int operation) {
    if (say_fd < 0 || (fd != guard_fd && fd != lock_fd)) return flock(fd, operation);
    int alone = operation & LOCK_EX;
    while (1) {
        if (fd == guard_fd) at("guard");
        int result = flock(fd, operation | LOCK_NB);
        if (result == 0) {
            if (fd == guard_fd) holds_guard = 1; else holds_lock = 1;
            did(fd == guard_fd ? "takes the guard" : alone ? "takes the lock" : "finds it free");
            return 0;
        }
        if (errno != EWOULDBLOCK) return result;
        if (operation & LOCK_NB) {
            did(alone ? "is refused" : "finds it held");
            errno = EWOULDBLOCK;
            return result;
        }
        did("waits");
        if (fd == lock_fd) at("lock");
    }
}

static int step_ftruncate(int fd, off_t length) {
    if (say_fd < 0 || fd != lock_fd) return ftruncate(fd, length);
    at("empty");
    int result = ftruncate(fd, length);
    did("empties the file");
    return result;
}

static ssize_t step_write(int fd, const void *bytes, size_t count) {
    if (say_fd < 0 || fd != lock_fd) return write(fd, bytes, count);
    at("write");
    ssize_t written = write(fd, bytes, count);
    say("writes ", bytes, written < 0 ? 0 : (size_t)written);
    return written;
}

static ssize_t step_pread(int fd, void *bytes, size_t count, off_t offset) {
    if (say_fd < 0 || fd != lock_fd) return pread(fd, bytes, count, offset);
    at("read");
    ssize_t found = pread(fd, bytes, count, offset);
    say("reads ", bytes, found < 0 ? 0 : (size_t)found);
    return found;
}

static int step_close(int fd) {
    if (say_fd < 0 || fd < 0 || (fd != guard_fd && fd != lock_fd)) return close(fd);
    int is_guard = fd == guard_fd, held = is_guard ? holds_guard : holds_lock;
    if (is_guard) guard_fd = -1; else lock_fd = -1;
    if (!held) return close(fd);
    at("let go");
    int result = close(fd);
    did(is_guard ? "drops the guard" : "lets go of the lock");
    return result;
}

// A command that found a watcher ends it. Here that says whom, and signals nobody: the number may be a stranger's.
static int step_kill(pid_t pid, int signal) {
    if (say_fd < 0 || signal == 0) return kill(pid, signal);
    char number[16];
    say("signals ", number, (size_t)snprintf(number, sizeof number, "%d", pid));
    _exit(0);
}

#define REPLACE(name) \
    __attribute__((used, section("__DATA,__interpose"))) static struct { const void *with, *what; } replace_##name = { \
        (const void *)step_##name, (const void *)name}
REPLACE(open);
REPLACE(flock);
REPLACE(ftruncate);
REPLACE(write);
REPLACE(pread);
REPLACE(close);
REPLACE(kill);
