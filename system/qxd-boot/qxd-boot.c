/*
 * qxd-boot - PID 1 trampoline of Qxd Linux.
 *
 * The boot menu written by rover starts it for generation N:
 *
 *     init=/qxd/gens/N/usr/lib/qxd/qxd-boot qxd.gen=N
 *
 * At that moment /usr does not resolve yet (/usr -> run/qxd/booted/usr and
 * /run is empty), so qxd-boot is linked statically and needs nothing else:
 *
 *   1. mount /dev, /proc and /run unless the kernel already did;
 *   2. pick the generation: N, unless N is the default generation, has never
 *      been confirmed (rover boot-ok) and already failed to finish booting
 *      MAX_TRIES times - then the last good generation, with a note in
 *      /run/qxd/fallback;
 *   3. /run/qxd/booted -> ../../qxd/gens/<picked>: now /usr resolves;
 *   4. mount /qxd read-only (rover remounts it in its own mount namespace);
 *   5. exec runit; if that fails, an emergency shell. PID 1 never returns.
 *
 * Kernel parameters: qxd.gen=N, qxd.autorollback=0 (always boot N).
 * The counters live in /qxd/state/boot: good holds the last confirmed
 * generation, N.tries the boot attempts of an unconfirmed one.
 */
#define _GNU_SOURCE
#include <errno.h>
#include <fcntl.h>
#include <stdarg.h>
#include <stdio.h>
#include <stdlib.h>
#include <string.h>
#include <sys/mount.h>
#include <sys/stat.h>
#include <unistd.h>

#define MAX_TRIES 2
#define STATE "/qxd/state/boot"

static void say(const char *fmt, ...)
{
	char buf[640];
	size_t len;
	va_list ap;

	len = (size_t)snprintf(buf, sizeof buf, "qxd-boot: ");
	va_start(ap, fmt);
	vsnprintf(buf + len, sizeof buf - len, fmt, ap);
	va_end(ap);
	len = strlen(buf);
	if (len < sizeof buf - 1)
		buf[len++] = '\n';
	if (write(2, buf, len) < 0)
		return; /* nowhere to report it */
}

/* Is DIR a mount point of another file system than its parent's? */
static int mounted(const char *dir)
{
	struct stat a, b;
	char parent[128];

	snprintf(parent, sizeof parent, "%s/..", dir);
	return stat(dir, &a) == 0 && stat(parent, &b) == 0 && a.st_dev != b.st_dev;
}

static void mount_fs(const char *type, const char *dir, unsigned long flags, const char *data)
{
	if (mounted(dir))
		return;
	mkdir(dir, 0755);
	if (mount(type, dir, type, flags, data) != 0)
		say("cannot mount %s on %s: %s", type, dir, strerror(errno));
}

/* fds 0-2 on the console, in case the kernel could not open it (no /dev). */
static void console(void)
{
	int fd;

	if (fcntl(1, F_GETFD) != -1)
		return;
	fd = open("/dev/console", O_RDWR | O_NOCTTY);
	if (fd < 0)
		return;
	dup2(fd, 0);
	dup2(fd, 1);
	dup2(fd, 2);
	if (fd > 2)
		close(fd);
}

/* First line of a small file ("" if there is none). */
static void slurp(const char *path, char *buf, size_t size)
{
	ssize_t n = -1;
	int fd = open(path, O_RDONLY | O_CLOEXEC);

	if (fd >= 0) {
		n = read(fd, buf, size - 1);
		close(fd);
	}
	buf[n > 0 ? n : 0] = '\0';
	buf[strcspn(buf, "\n")] = '\0';
}

/* Write a small file so that a power cut leaves the old or the new one. */
static int put(const char *dir, const char *name, const char *text)
{
	char path[128], tmp[136];
	size_t len = strlen(text);
	int fd, ok;

	snprintf(path, sizeof path, "%s/%s", dir, name);
	snprintf(tmp, sizeof tmp, "%s.new", path);
	fd = open(tmp, O_WRONLY | O_CREAT | O_TRUNC | O_CLOEXEC, 0644);
	if (fd < 0)
		return -1;
	ok = write(fd, text, len) == (ssize_t)len && fsync(fd) == 0;
	close(fd);
	if (!ok || rename(tmp, path) != 0) {
		unlink(tmp);
		return -1;
	}
	fd = open(dir, O_RDONLY | O_DIRECTORY | O_CLOEXEC);
	if (fd >= 0) {
		fsync(fd);
		close(fd);
	}
	return 0;
}

/* Value of NAME=VALUE on the kernel command line; the last one wins. */
static void param(const char *cmdline, const char *name, char *out, size_t size)
{
	size_t len = strlen(name), n;
	const char *p = cmdline, *end;

	out[0] = '\0';
	while (*p) {
		p += strspn(p, " ");
		end = p + strcspn(p, " ");
		if ((size_t)(end - p) > len && strncmp(p, name, len) == 0 && p[len] == '=') {
			n = (size_t)(end - p) - len - 1;
			if (n >= size)
				n = size - 1;
			memcpy(out, p + len + 1, n);
			out[n] = '\0';
		}
		p = end;
	}
}

/* Generation names are plain numbers: nothing else reaches a path. */
static int valid(const char *gen)
{
	size_t n = strlen(gen);

	if (n == 0 || n > 9)
		return 0;
	return strspn(gen, "0123456789") == n;
}

static int exists(const char *gen)
{
	char path[64];
	struct stat st;

	if (!valid(gen))
		return 0;
	snprintf(path, sizeof path, "/qxd/gens/%s/usr", gen);
	return stat(path, &st) == 0 && S_ISDIR(st.st_mode);
}

/* The default generation: /qxd/gens/current -> N. */
static void current(char *out, size_t size)
{
	char link[64];
	ssize_t n = readlink("/qxd/gens/current", link, sizeof link - 1);
	const char *base;

	out[0] = '\0';
	if (n <= 0)
		return;
	link[n] = '\0';
	base = strrchr(link, '/');
	base = base ? base + 1 : link;
	if (valid(base) && strlen(base) < size)
		memcpy(out, base, strlen(base) + 1);
}

static _Noreturn void emergency(void)
{
	static char *const sh[] = { "sh", NULL };

	say("starting an emergency shell: the system is NOT booted");
	execv("/usr/bin/sh", sh);
	say("no shell either (%s); stopping here", strerror(errno));
	for (;;)
		pause();
}

int main(int argc, char **argv)
{
	static char *const runit[] = { "runit-init", NULL };
	char cmdline[4096], gen[16], cur[16], good[16], noroll[8];
	char path[64], buf[24], note[400] = "";
	const char *pick;
	int tries;

	if (getpid() != 1) {
		say("not PID 1: the kernel starts me with init=%s qxd.gen=N", argc > 0 ? argv[0] : "qxd-boot");
		return 1;
	}
	umask(022);
	mount_fs("devtmpfs", "/dev", MS_NOSUID, "mode=0755");
	console();
	mount_fs("proc", "/proc", MS_NOSUID | MS_NODEV | MS_NOEXEC, NULL);
	mount_fs("tmpfs", "/run", MS_NOSUID | MS_NODEV, "mode=0755");

	slurp("/proc/cmdline", cmdline, sizeof cmdline);
	param(cmdline, "qxd.gen", gen, sizeof gen);
	param(cmdline, "qxd.autorollback", noroll, sizeof noroll);
	current(cur, sizeof cur);
	slurp(STATE "/good", good, sizeof good);
	if (!valid(good))
		good[0] = '\0';

	pick = gen;
	if (!exists(gen)) {
		/* No qxd.gen (a hand-made entry) or a generation that is gone. */
		pick = exists(cur) ? cur : good;
		if (gen[0])
			snprintf(note, sizeof note, "generation %.9s does not exist; starting generation %s", gen, pick);
	} else if (strcmp(gen, good) != 0) {
		/* Not confirmed yet: count this attempt, or fall back. Only the
		 * default entry falls back: a generation picked by hand in the
		 * menu is what the user asked for. */
		snprintf(path, sizeof path, STATE "/%s.tries", gen);
		slurp(path, buf, sizeof buf);
		tries = atoi(buf);
		if (tries >= MAX_TRIES && strcmp(noroll, "0") != 0 && strcmp(gen, cur) == 0 && exists(good)) {
			snprintf(note, sizeof note,
				 "generation %s did not finish booting %d times; starting generation %s, the last good one. "
				 "'rover rollback' makes it the default; booting with qxd.autorollback=0 tries %s again",
				 gen, tries, good, gen);
			pick = good;
		} else {
			mkdir(STATE, 0755);
			snprintf(buf, sizeof buf, "%d\n", tries + 1);
			snprintf(path, sizeof path, "%s.tries", gen);
			if (put(STATE, path, buf) != 0)
				say("cannot count this boot attempt in " STATE ": %s", strerror(errno));
		}
	}
	if (!exists(pick)) {
		say("no generation to boot in /qxd/gens");
		emergency();
	}

	mkdir("/run/qxd", 0755);
	snprintf(path, sizeof path, "../../qxd/gens/%s", pick);
	unlink("/run/qxd/booted");
	if (symlink(path, "/run/qxd/booted") != 0)
		say("cannot link /run/qxd/booted: %s", strerror(errno));
	if (note[0]) {
		say("%s", note);
		size_t n = strlen(note);
		if (n < sizeof note - 1) {
			note[n] = '\n';
			note[n + 1] = '\0';
		}
		put("/run/qxd", "fallback", note);
	}

	/* From here on only rover writes /qxd, in its own mount namespace. */
	if (mount("/qxd", "/qxd", NULL, MS_BIND, NULL) != 0 ||
	    mount(NULL, "/qxd", NULL, MS_BIND | MS_REMOUNT | MS_RDONLY, NULL) != 0)
		say("cannot make /qxd read-only: %s", strerror(errno));

	execv("/usr/bin/runit-init", runit);
	say("cannot start /usr/bin/runit-init: %s", strerror(errno));
	emergency();
}
