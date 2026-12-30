/* SPDX-License-Identifier: MIT */
#include <assert.h>
#include <stdio.h>
#include <string.h>
#include "xg_error_log.h"

static char output[XG_ERROR_LOG_LIMIT + 1];
static unsigned int bytes, lines, tests;

static void collect(const char *line, int n)
{
	assert(n >= 0 && n <= 200 && bytes + n + 1 <= 32768);
	assert(!memchr(line, '\n', n) && !memchr(line, 0, n));
	memcpy(output + bytes, line, n);
	bytes += n;
	output[bytes++] = '\n';
	lines++;
}

static void check(char *text, unsigned int len, int cut,
		  unsigned int count, unsigned int size, const char *tail)
{
	lines = bytes = 0;
	xg_error_log_lines(text, len, cut, collect);
	assert(lines == count && bytes == size && bytes >= strlen(tail));
	assert(!memcmp(output + bytes - strlen(tail), tail, strlen(tail)));
	tests++;
}

int main(void)
{
	static char text[32769];
	char mixed[] = "a\0b\n\nc";
	char short_line[] = "abc";

	check(NULL, 0, 0, 0, 0, "");
	check(short_line, 3, 0, 1, 4, "abc\n");
	check(mixed, sizeof(mixed) - 1, 0, 3, 7, "a?b\n\nc\n");
	check(short_line, 3, 1, 2, 8, "abc\ncut\n");

	memset(text, 'x', sizeof(text));
	check(text, 200, 0, 1, 201, "x\n");
	check(text, 201, 0, 2, 203, "x\nx\n");
	check(text, 1000, 0, 5, 1005, "x\n");
	check(text, 32768, 0, 164, 32767, "x\ncut\n");
	check(text, 32769, 0, 164, 32767, "x\ncut\n");
	text[200] = '\n';
	check(text, 201, 0, 1, 201, "x\n");

	for (unsigned int i = 127; i < sizeof(text); i += 128)
		text[i] = '\n';
	text[200] = 'x';
	check(text, 32768, 0, 256, 32768, "x\n");
	assert(!memcmp(text, output, 32768));
	check(text, 32769, 0, 257, 32768, "x\ncut\n");
	printf("error log: %u cases passed\n", tests);
}
