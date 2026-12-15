# Space Garbo

An Odin graphics experiment using SDL3 and WebGPU. The entry point is
`main.odin`; the shader is embedded from `shader.wgsl` at build time.

## Windows development

Requirements:

- Odin **dev-2026-12** (Windows amd64 release, including its vendor libraries).
- Visual Studio 2022 C++ build tools and Windows SDK.
- A GPU and driver supporting WebGPU through Vulkan or Direct3D 12.

The local setup uses Odin from
`%LOCALAPPDATA%\Programs\Odin\dev-2026-12\dist`. It has also been added to the
user PATH; restart existing terminals to use `odin` directly.

From PowerShell in this folder:

```powershell
.\dev.ps1 check   # Type-check
.\dev.ps1 build   # Build a debug executable and copy SDL3.dll
.\dev.ps1         # Build and run
```

If local script execution is restricted, use:

```powershell
powershell -ExecutionPolicy Bypass -File .\dev.ps1
```

## Linux development

Requirements:

- Odin (with its vendor libraries; wgpu-native for Linux ships in
  `vendor/wgpu/lib`).
- SDL3 installed as a system library (`libSDL3.so` on the linker path).
- A GPU and driver supporting Vulkan.

From a shell in this folder:

```sh
./dev.sh check   # Type-check
./dev.sh build   # Build a debug executable
./dev.sh         # Build and run
```

## Notes

Build output is in `build/` and is ignored by Git. Press Escape or close the
window to exit. Rebuild after changing the shader. No API keys, environment
files, or external services are required.
