#!/bin/bash
# run.sh <run number> <part> <minutes>: random programs for the shader translator (metal2vulkan must lie in this folder).
# Every program runs natively (with the sanitizers, too) and, translated, on Mesa's software Vulkan driver; the results must be equal.
# Each part has seeds of its own. After <minutes> the search stops; what was found gets at most 12 more minutes to be shrunk.
cd "$(dirname "$0")" || exit 1; chmod +x metal2vulkan
sudo sysctl -q vm.mmap_rnd_bits=28 kernel.yama.ptrace_scope=0   # the sanitizers of clang 18 need the first, gdb on the Vulkan process the second
clang -O1 host.c -o vkhost -lvulkan && clang++ -O1 -c main.cpp -o main.o && clang++ -O0 -fsanitize=undefined,address -c main.cpp -o main_san.o && clang++ -O0 -fsanitize=memory -c main.cpp -o main_msan.o || exit 1
rm -f stop; export SEED0=$((100000000 + $1 % 400 * 8000000 + $2 * 400000))
echo "seeds from $SEED0, $(nproc) workers, $3 minutes"
python3 run.py ci "$(nproc)" > run.log 2>&1 & w=$!
sleep $(($3 * 60)); touch stop; wait $w
python3 reduce.py ci > reduce.log 2>&1 & r=$!
for _ in $(seq 72); do sleep 10; n=$(ls -d found/ci/wrong/* 2> /dev/null | wc -l); [ "$(ls -d red/ci/wrong-* 2> /dev/null | wc -l)" -ge "$n" ] && break; done
kill $r 2> /dev/null; tail -3 run.log; python3 report.py .
