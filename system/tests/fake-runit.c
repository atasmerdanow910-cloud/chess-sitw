/* Stands in for runit-init in the qxd-boot tests: reports what it sees. */
#include <errno.h>
#include <fcntl.h>
#include <stdio.h>
#include <unistd.h>

int main(void)
{
	char link[128] = "", buf[512] = "";
	ssize_t n;
	int fd;

	printf("pid=%d\n", (int)getpid());
	n = readlink("/run/qxd/booted", link, sizeof link - 1);
	if (n > 0)
		link[n] = '\0';
	printf("booted=%s\n", link);
	fd = open("/qxd/probe", O_WRONLY | O_CREAT, 0644);
	printf("qxd=%s\n", fd < 0 && errno == EROFS ? "ro" : "rw");
	if (fd >= 0) {
		close(fd);
		unlink("/qxd/probe");
	}
	/* The restore tests put a line in /etc/marker of each state. */
	fd = open("/etc/marker", O_RDONLY);
	if (fd >= 0) {
		n = read(fd, buf, sizeof buf - 1);
		buf[n > 0 ? n : 0] = '\0';
		close(fd);
		printf("marker=%s", buf);
	}
	/* What qxd-boot reports of a qxd.restore it did not carry out. */
	fd = open("/run/qxd/restore", O_RDONLY);
	if (fd >= 0) {
		n = read(fd, buf, sizeof buf - 1);
		buf[n > 0 ? n : 0] = '\0';
		close(fd);
		printf("restore:%s", buf);
	}
	fd = open("/run/qxd/fallback", O_RDONLY);
	if (fd < 0) {
		printf("fallback=none\n");
		return 0;
	}
	n = read(fd, buf, sizeof buf - 1);
	if (n > 0)
		buf[n] = '\0';
	close(fd);
	printf("fallback=%s", buf);
	return 0;
}
