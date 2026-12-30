/* SPDX-License-Identifier: MIT */
#ifndef XG_ERROR_LOG_H
#define XG_ERROR_LOG_H

#define XG_ERROR_LOG_LIMIT (32u * 1024)
#define XG_ERROR_LOG_LINE 200u

/* Count inserted newlines before reserving space for a final "cut" line. */
static inline void
xg_error_log_lines(char *text, unsigned int len, int cut,
		   void (*emit)(const char *, int))
{
	unsigned int i, start = 0, total, left;

	if (len > XG_ERROR_LOG_LIMIT) {
		len = XG_ERROR_LOG_LIMIT;
		cut = 1;
	}
	total = len;
	for (i = 0; i < len; i++) {
		if (!text[i])
			text[i] = '?';
		if (text[i] == '\n')
			start = i + 1;
		else if (i - start == XG_ERROR_LOG_LINE) {
			start = i;
			total++;
		}
	}
	if (total + (start < len) > XG_ERROR_LOG_LIMIT)
		cut = 1;

	left = XG_ERROR_LOG_LIMIT - (cut ? sizeof("cut\n") - 1 : 0);
	while (len && left) {
		unsigned int n = 0;

		if (left == 1 && *text != '\n')
			break;

		while (n < len && n < XG_ERROR_LOG_LINE && text[n] != '\n')
			n++;
		if (n >= left)
			n = left - 1;
		emit(text, n);
		left -= n + 1;
		if (n < len && text[n] == '\n')
			n++;
		text += n;
		len -= n;
	}
	if (cut)
		emit("cut", 3);
}

#endif
