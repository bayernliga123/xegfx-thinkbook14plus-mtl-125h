#!/bin/bash
# Build the same VM and FreeBSD pctrie as the cap test, without instrumentation.
exec bash "$(dirname "$0")/test_xg_vm_cap.sh" --bench
