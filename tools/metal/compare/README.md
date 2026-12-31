# Framework tests to compare with Apple's driver

Programs that use Core Animation, PDFKit, SceneKit, SpriteKit, Metal Performance Shaders and IOSurface and check the picture or the numbers that come out.
Each prints one `PASS` or `FAIL` line per check.

`bash tools/metal/compare/run.sh` builds and runs all of them with the Metal driver of the Mac it runs on. The workflow
[`compare.yml`](../../../.github/workflows/compare.yml) does that on GitHub's Macs. A check that fails there too is a mistake in the test or the way the framework works, not a fault of the driver in this repository.

`surface_lock.m` asks one question more: does `IOSurfaceLock` wait for the GPU when a frame was scheduled but is not finished?
