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
 * Kernel parameters: qxd.gen=N, qxd.autorollback=0 (always boot N),
 * qxd.restore=NAME (an entry of the menu's "Restore points": before step 2,
 * the root subvolume becomes a copy of the snapshot rover took before an
 * update, see restore()).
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
#include <linux/btrfs.h>
#include <linux/magic.h>
#include <sys/ioctl.h>
#include <sys/mount.h>
#include <sys/stat.h>
#include <sys/statfs.h>
#include <time.h>
#include <unistd.h>

#define MAX_TRIES 2
#define STATE "/qxd/state/boot"
/* The top-level subvolume with rover's snapshots (mounted on /.snapshots). */
#define SNAPSHOTS "@snapshots"
/* What qxd-boot tells itself after switching to a restored root. */
#define RESTORED "--qxd-restored"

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
	char path[512], tmp[520];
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

/* Snapshot names as rover makes them: letters, digits, '.', '_', '-'. */
static int snapshot_name(const char *s)
{
	size_t n = strlen(s);

	if (n == 0 || n > 64 || s[0] == '.')
		return 0;
	return strspn(s, "ABCDEFGHIJKLMNOPQRSTUVWXYZabcdefghijklmnopqrstuvwxyz0123456789._-") == n;
}

/* The root directory of a Btrfs subvolume is inode 256. */
static int subvolume(const char *path)
{
	struct stat st;

	return stat(path, &st) == 0 && S_ISDIR(st.st_mode) && st.st_ino == 256;
}

/* Device and subvolume (its path from the top level, "/@") of the Btrfs
 * mounted on /, and the mount flags to mount it again with. */
static int root_btrfs(char *dev, size_t dsize, char *sub, size_t ssize, unsigned long *flags)
{
	char line[1024], root[256], point[256], opts[256], type[32], src[256], *o, *save;
	const char *dash;
	FILE *f = fopen("/proc/self/mountinfo", "re");
	int found = 0;

	if (f == NULL)
		return -1;
	while (fgets(line, sizeof line, f)) {
		dash = strstr(line, " - ");
		if (dash == NULL || sscanf(line, "%*s %*s %*s %255s %255s %255s", root, point, opts) != 3 ||
		    sscanf(dash + 3, "%31s %255s", type, src) != 2 || strcmp(point, "/") != 0)
			continue;
		/* The last mount on / is the one in use. Escaped names (\040)
		 * are not ones rover's installer makes. */
		found = strcmp(type, "btrfs") == 0 && !strchr(src, '\\') && !strchr(root, '\\');
		if (!found)
			continue;
		snprintf(dev, dsize, "%s", src);
		snprintf(sub, ssize, "%s", root);
		*flags = 0;
		for (o = strtok_r(opts, ",", &save); o; o = strtok_r(NULL, ",", &save)) {
			if (strcmp(o, "ro") == 0)
				*flags |= MS_RDONLY;
			else if (strcmp(o, "noatime") == 0)
				*flags |= MS_NOATIME;
			else if (strcmp(o, "nodiratime") == 0)
				*flags |= MS_NODIRATIME;
			else if (strcmp(o, "nosuid") == 0)
				*flags |= MS_NOSUID;
			else if (strcmp(o, "nodev") == 0)
				*flags |= MS_NODEV;
		}
	}
	fclose(f);
	return found ? 0 : -1;
}

/* Move the mounts on /dev, /proc and /sys (those there are) under ROOT, or
 * back from it (BACK). */
static void move_api(const char *root, int back)
{
	static const char *const api[] = { "/dev", "/proc", "/sys" };
	char in[300];
	size_t i;

	for (i = 0; i < sizeof api / sizeof api[0]; i++) {
		snprintf(in, sizeof in, "%s%s", root, api[i]);
		if (!mounted(back ? in : api[i]))
			continue;
		mkdir(in, 0755);
		if (mount(back ? in : api[i], back ? api[i] : in, NULL, MS_MOVE, NULL) != 0)
			say("cannot move %s: %s", back ? in : api[i], strerror(errno));
	}
}

static char restore_why[256];

static void not_restored(const char *fmt, ...) __attribute__((format(printf, 1, 2)));

/* qxd.restore is not carried out: say why, and keep it for /run/qxd/restore. */
static void not_restored(const char *fmt, ...)
{
	va_list ap;

	va_start(ap, fmt);
	vsnprintf(restore_why, sizeof restore_why, fmt, ap);
	va_end(ap);
	say("%s; booting without restoring", restore_why);
}

/* Undo steps 1 and 2 of restore(): drop the copy NEW (a subvolume in TOP)
 * and give the moved root CUR its place back. */
static int undo_restore(const char *top, const char *sub, const char *aside, const char *cur)
{
	struct btrfs_ioctl_vol_args args;
	int fd, ok;

	memset(&args, 0, sizeof args);
	snprintf(args.name, sizeof args.name, "%s", sub + 1);
	fd = open(top, O_RDONLY | O_DIRECTORY | O_CLOEXEC);
	ok = fd >= 0 && ioctl(fd, BTRFS_IOC_SNAP_DESTROY, &args) == 0 && rename(aside, cur) == 0;
	if (!ok)
		say("cannot undo the restore: %s", strerror(errno));
	if (fd >= 0)
		close(fd);
	return ok;
}

/*
 * qxd.restore=NAME: return the system to the state rover saved in the
 * read-only snapshot @snapshots/NAME before an update.
 *
 *   1. the present root subvolume (/@) is moved aside, to
 *      @snapshots/before-restore-<UTC time>: nothing is deleted;
 *   2. a writable snapshot of @snapshots/NAME takes its place, with the note
 *      /qxd/state/restored for rover;
 *   3. the copy is booted at once, the way switch_root does it (mounted,
 *      /dev /proc /sys moved into it, moved over /, chroot), by its own
 *      qxd-boot of the generation the menu entry names.
 *
 * All or nothing: when step 3 fails, the copy is dropped and the root moved
 * back, and this boot goes on as if qxd.restore were not there. No reboot:
 * the boot menu still lists the generations of the state set aside, and
 * rover rewrites it in runit stage 1 when it finds the note. Returns only
 * when nothing was changed (0), or, if undoing failed, with the copy in
 * place for the next boot (1).
 */
static int restore(const char *name, const char *gen)
{
	static char *argv[] = { NULL, RESTORED, NULL };
	static const char top[] = "/run/qxd/top", newroot[] = "/run/qxd/newroot";
	char dev[256], sub[256], src[384], cur[512], aside[512], opts[300], stamp[32], kept[64];
	char state[600], note[400], init[64], cgen[16];
	struct btrfs_ioctl_vol_args_v2 args;
	unsigned long flags = 0;
	struct statfs sf;
	struct tm tm;
	time_t now;
	int dst, from, err, i;

	if (!snapshot_name(name)) {
		not_restored("qxd.restore=%.64s is not a snapshot name", name);
		return 0;
	}
	if (statfs("/", &sf) != 0 || (unsigned long)sf.f_type != BTRFS_SUPER_MAGIC ||
	    root_btrfs(dev, sizeof dev, sub, sizeof sub, &flags) != 0) {
		not_restored("qxd.restore needs a Btrfs root");
		return 0;
	}
	if (sub[0] != '/' || sub[1] == '\0' || strchr(sub + 1, '/') != NULL) {
		not_restored("the root is subvolume %.200s, not one of the top level", sub);
		return 0;
	}
	mkdir("/run/qxd", 0755);
	mkdir(top, 0700);
	if (mount(dev, top, "btrfs", MS_NOSUID | MS_NODEV | MS_NOEXEC, "subvolid=5") != 0) {
		not_restored("cannot mount the top level of %.200s: %s", dev, strerror(errno));
		return 0;
	}
	snprintf(src, sizeof src, "%s/" SNAPSHOTS "/%s", top, name);
	snprintf(cur, sizeof cur, "%s%s", top, sub);
	if (!subvolume(src) || !subvolume(cur)) {
		not_restored("no snapshot %s in " SNAPSHOTS, name);
		umount(top);
		return 0;
	}

	now = time(NULL);
	gmtime_r(&now, &tm);
	strftime(stamp, sizeof stamp, "%Y%m%d-%H%M%S", &tm);
	/* A second restore within the same second gets -2, -3, ... */
	for (i = 1; i < 10; i++) {
		if (i == 1)
			snprintf(kept, sizeof kept, "before-restore-%s", stamp);
		else
			snprintf(kept, sizeof kept, "before-restore-%s-%d", stamp, i);
		snprintf(aside, sizeof aside, "%s/" SNAPSHOTS "/%s", top, kept);
		if (rename(cur, aside) == 0)
			break;
		if (errno != EEXIST && errno != ENOTEMPTY)
			i = 10;
	}
	if (i >= 10) {
		not_restored("cannot move %.200s aside: %s", sub, strerror(errno));
		umount(top);
		return 0;
	}
	memset(&args, 0, sizeof args);
	dst = open(top, O_RDONLY | O_DIRECTORY | O_CLOEXEC);
	from = open(src, O_RDONLY | O_DIRECTORY | O_CLOEXEC);
	args.fd = from;
	snprintf(args.name, sizeof args.name, "%s", sub + 1);
	err = (dst < 0 || from < 0 || ioctl(dst, BTRFS_IOC_SNAP_CREATE_V2, &args) != 0) ? errno : 0;
	if (dst >= 0)
		close(dst);
	if (from >= 0)
		close(from);
	if (err) {
		if (rename(aside, cur) != 0)
			say("cannot move %s back: %s", sub, strerror(errno));
		not_restored("cannot copy snapshot %s: %s", name, strerror(err));
		umount(top);
		return 0;
	}
	snprintf(state, sizeof state, "%s/qxd/state", cur);
	mkdir(state, 0755);
	snprintf(note, sizeof note, "snapshot=%s\naside=" SNAPSHOTS "/%s\n", name, kept);
	if (put(state, "restored", note) != 0)
		say("cannot leave a note in %s: %s", state, strerror(errno));
	sync();

	snprintf(opts, sizeof opts, "subvol=%s", sub);
	mkdir(newroot, 0755);
	if (mount(dev, newroot, "btrfs", flags, opts) != 0) {
		err = errno;
		if (!undo_restore(top, sub, aside, cur)) {
			umount(top);
			say("snapshot %s is restored but cannot be mounted (%s): it is used from the next boot",
			    name, strerror(err));
			return 1;
		}
		umount(top);
		not_restored("cannot mount the restored root: %s", strerror(err));
		return 0;
	}
	move_api(newroot, 0);
	if (chdir(newroot) != 0 || mount(newroot, "/", NULL, MS_MOVE, NULL) != 0) {
		err = errno;
		move_api(newroot, 1);
		if (chdir("/") != 0 || umount(newroot) != 0)
			say("cannot unmount %s: %s", newroot, strerror(errno));
		if (!undo_restore(top, sub, aside, cur)) {
			umount(top);
			say("snapshot %s is restored but cannot be switched to (%s): it is used from the next boot",
			    name, strerror(err));
			return 1;
		}
		umount(top);
		not_restored("cannot switch to the restored root: %s", strerror(err));
		return 0;
	}
	/* Still reachable from the old root until the chroot below. */
	if (umount2(top, MNT_DETACH) != 0)
		say("cannot unmount %s: %s", top, strerror(errno));
	if (chroot(".") != 0 || chdir("/") != 0) {
		say("cannot enter the restored root: %s", strerror(errno));
		emergency();
	}
	say("restored the system to snapshot %s; the state before is kept as " SNAPSHOTS "/%s", name, kept);
	/* The generation the entry names, or the restored root's default. */
	if (!exists(gen)) {
		current(cgen, sizeof cgen);
		gen = cgen;
	}
	snprintf(init, sizeof init, "/qxd/gens/%s/usr/lib/qxd/qxd-boot", gen);
	argv[0] = init;
	execv(init, argv);
	say("cannot start %s in the restored root: %s", init, strerror(errno));
	emergency();
}

int main(int argc, char **argv)
{
	static char *const runit[] = { "runit-init", NULL };
	char cmdline[4096], gen[16], cur[16], good[16], noroll[8], snap[80];
	char path[64], buf[24], note[400] = "", text[400];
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
	param(cmdline, "qxd.restore", snap, sizeof snap);
	if (snap[0] && !(argc > 1 && strcmp(argv[1], RESTORED) == 0)) {
		/* Back here only without a switch: tell rover (rover activate). */
		if (restore(snap, gen))
			snprintf(text, sizeof text, "snapshot=%.79s\nresult=next-boot\n", snap);
		else
			snprintf(text, sizeof text, "snapshot=%.79s\nresult=failed\nreason=%s\n", snap, restore_why);
		mkdir("/run/qxd", 0755);
		if (put("/run/qxd", "restore", text) != 0)
			say("cannot write /run/qxd/restore: %s", strerror(errno));
	}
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
