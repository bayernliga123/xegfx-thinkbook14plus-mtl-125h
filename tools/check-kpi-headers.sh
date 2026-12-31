#!/bin/bash
set -eu
if [ "$#" -ne 1 ] || [ ! -d "$1/sys/compat/linuxkpi/common" ]; then
	echo "Usage: $0 <freebsd dir> (must contain sys/compat/linuxkpi/common)" >&2
	exit 2
fi
cd "$1/sys/compat/linuxkpi/common"
if ! shasum -a 256 --check --quiet <<'SHA256'
2b426953c520f8a73fe6eebe5a865609472756535b4544422384af8011412ea9  include/linux/pm_runtime.h
fbb951684fde7f55d11d7c2a3ef3c7892e45a1a9e8c7828e0e6dd61332a5c1d4  include/linux/workqueue.h
ae0490c2208612da24671f6de1b8d9d871dfd4acab169649f632de111e581f26  include/linux/hrtimer.h
aa3c4e1e9e469f5fa8c3a8617b15c96a9ba0cf9349714ca933fc39b016e3bc91  include/linux/timer.h
49b9924ee6d9b476980c663ba069db0903d47803920ece7133ee155b79f7f00c  include/linux/mm.h
429cd8752f55dcd62b94e2f0b5deb1e4ee325144e987b3252d287f1faeb4e622  include/linux/irq_work.h
fd60751f5729f7678d7c6cca28fd8e4934a9fa09190e4a05ecc0375f151fd544  src/linux_work.c
4ffcd022defaa24adb5e715be38c3eb1615bc943aa3644a38f26f6e67c253358  src/linux_xarray.c
SHA256
then
	echo "LinuxKPI changed. For each failure, read this file again, then update the list in check-kpi-headers.sh." >&2
	exit 1
fi
