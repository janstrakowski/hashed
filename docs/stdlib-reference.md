# Hashed Standard Library Reference

> **Snapshot Version:** Commit `b14a06e` (`b14a06e53e762f3a25f339e59dc3b449d7a3b3a76dd04607a9d83fdb14fb46bc`)  
> **Commit Date:** 2026-12-25  
> **Commit Summary:** *Port examples/dice completely to pure Hashed and remove C renderer/protocol files*  
>
> **Note:** Hashed is in early development. This reference documents the standard library (`std/`) as implemented at commit `b14a06e` and is versioned by commit rather than updated on every individual change.

---

## 1. Overview & Module Layout

The standard library is a Hashed directory module rooted at `std/`. Each `.hd` file and subdirectory is exposed as a submodule under `std`:

```text
std/
├── module.hd              # std (root metadata)
├── io.hd                  # std.io (Linux amd64 stdin/stdout/stderr syscalls)
├── fs.hd                  # std.fs (Linux amd64 filesystem syscalls)
├── str.hd                 # std.str (string utilities)
├── math.hd                # std.math (constants & integer math)
├── vec.hd                 # std.vec (vector/matrix helpers for CPU & SPIR-V)
├── collections.hd         # std.collections (type descriptors & struct constructors)
├── time.hd                # std.time (Linux monotonic clock)
├── rand.hd                # std.rand (Linux getrandom CSPRNG)
├── build.hd               # std.build (compile-time linking helpers)
├── compile.hd             # std.compile (multi-backend compilation helpers)
├── gpu.hd                 # std.gpu (shader compilation & compute dispatch helpers)
├── dynlib.hd              # std.dynlib (runtime dynamic library helpers)
├── pthread.hd             # std.pthread (POSIX threads & mutexes via libc.so.6)
├── pulse.hd               # std.pulse (PulseAudio client bindings)
├── wayland.hd             # std.wayland (Wayland core + xdg-shell bindings)
├── vulkan.hd              # std.vulkan (Vulkan 1.4 bindings)
└── sys/
    └── linux_amd64.hd     # std.sys.linux_amd64 (all 386 Linux x86_64 syscalls)
```

For compiler and runtime built-ins (`print`, `println`, `len`, `syscall`, `alloc_buf`, `read_*`, `write_*`, `dynlib_*`, `proc_ptr`, etc.), see [Language Reference — Section 12](language-reference.md#12-built-in-functions-reference).

---

## 2. `std` (`std/module.hd`)

Root module metadata.

| Symbol | Value | Description |
| --- | --- | --- |
| `version` | `"0.1.0"` | Standard library version string. |

---

## 3. `std.io` (`std/io.hd`)

Low-level standard I/O wrappers over Linux amd64 `SYS_READ` / `SYS_WRITE`.

### Constants

| Constant | Value |
| --- | --- |
| `STDIN` | `0` |
| `STDOUT` | `1` |
| `STDERR` | `2` |
| `SYS_READ` | `0` |
| `SYS_WRITE` | `1` |

### Procedures

| Procedure | Description |
| --- | --- |
| `write_bytes(fd: int, buf: string, count: int) -> int` | Writes `count` bytes from `buf` to file descriptor `fd`. |
| `write(text: string) -> int` | Writes `text` to `STDOUT`. |
| `writeln(text: string) -> int` | Writes `text` followed by `"\n"` to `STDOUT`; returns bytes written + 1. |
| `eprint(text: string) -> int` | Writes `text` to `STDERR`. |
| `eprintln(text: string) -> int` | Writes `text` followed by `"\n"` to `STDERR`; returns bytes written + 1. |
| `read_bytes(fd: int, buf: string, count: int) -> int` | Reads up to `count` bytes from `fd` into `buf`. |

---

## 4. `std.fs` (`std/fs.hd`)

Filesystem syscall constants and wrappers for Linux amd64.

### Open Flag Constants

| Constant | Value |
| --- | --- |
| `O_RDONLY` | `0` |
| `O_WRONLY` | `1` |
| `O_RDWR` | `2` |
| `O_CREAT` | `64` |
| `O_TRUNC` | `512` |
| `O_APPEND` | `1024` |

### Syscall Number Constants

`SYS_READ` (`0`), `SYS_WRITE` (`1`), `SYS_OPEN` (`2`), `SYS_CLOSE` (`3`), `SYS_STAT` (`4`), `SYS_FSTAT` (`5`), `SYS_LSTAT` (`6`), `SYS_ACCESS` (`21`), `SYS_GETCWD` (`79`), `SYS_CHDIR` (`80`), `SYS_RENAME` (`82`), `SYS_MKDIR` (`83`), `SYS_RMDIR` (`84`), `SYS_UNLINK` (`87`), `SYS_CHMOD` (`90`).

### Procedures

| Procedure | Description |
| --- | --- |
| `open(path: string, flags: int, mode: int) -> int` | Opens a file; returns file descriptor or negative errno. |
| `close(fd: int) -> int` | Closes file descriptor `fd`. |
| `read(fd: int, buf: string, count: int) -> int` | Reads up to `count` bytes from `fd`. |
| `write(fd: int, buf: string, count: int) -> int` | Writes `count` bytes to `fd`. |
| `stat(path: string, buf: int) -> int` | Calls `stat(2)` into raw buffer `buf`. |
| `fstat(fd: int, buf: int) -> int` | Calls `fstat(2)` on `fd` into `buf`. |
| `lstat(path: string, buf: int) -> int` | Calls `lstat(2)` (does not follow symlinks) into `buf`. |
| `access(path: string, mode: int) -> int` | Checks file accessibility (`access(2)`). |
| `getcwd(buf: int, size: int) -> int` | Writes current working directory into `buf`. |
| `chdir(path: string) -> int` | Changes current working directory. |
| `rename(old_path: string, new_path: string) -> int` | Renames/moves a path. |
| `mkdir(path: string, mode: int) -> int` | Creates a directory. |
| `rmdir(path: string) -> int` | Removes an empty directory. |
| `unlink(path: string) -> int` | Removes a file/link. |
| `chmod(path: string, mode: int) -> int` | Changes file permissions. |

---

## 5. `std.str` (`std/str.hd`)

String helper procedures.

| Procedure | Description |
| --- | --- |
| `length(s: string) -> int` | Returns byte length of `s` (wraps `len`). |
| `is_empty(s: string) -> bool` | Returns `true` if `len(s) == 0`. |
| `concat(a: string, b: string) -> string` | Concatenates `a + b`. |
| `repeat(s: string, count: int) -> string` | Repeats `s` `count` times. |

---

## 6. `std.math` (`std/math.hd`)

Mathematical constants and integer math utilities.

### Constants

| Constant | Value |
| --- | --- |
| `PI` | `3.141592653589793` |
| `E` | `2.718281828459045` |
| `TAU` | `6.283185307179586` |

### Procedures

| Procedure | Description |
| --- | --- |
| `abs(x: int) -> int` | Absolute value of `x`. |
| `min(a: int, b: int) -> int` | Minimum of `a` and `b`. |
| `max(a: int, b: int) -> int` | Maximum of `a` and `b`. |
| `clamp(x: int, lo: int, hi: int) -> int` | Clamps `x` to `[lo, hi]`. |
| `pow(base: int, exp: int) -> int` | Integer exponentiation (`base^exp`, `exp >= 0`). |
| `gcd(a: int, b: int) -> int` | Greatest common divisor (Euclidean algorithm). |
| `factorial(n: int) -> int` | Computes `n!`. |

---

## 7. `std.vec` (`std/vec.hd`)

Vector and matrix constructors and dot-product helpers for CPU and SPIR-V shader code.

| Procedure | Description |
| --- | --- |
| `make_vec2(x: float, y: float) -> tuple` | Constructs a 2-component vector via `vec2`. |
| `make_vec3(x: float, y: float, z: float) -> tuple` | Constructs a 3-component vector via `vec3`. |
| `make_vec4(x: float, y: float, z: float, w: float) -> tuple` | Constructs a 4-component vector via `vec4`. |
| `identity_mat2() -> tuple` | Returns the 2×2 identity matrix. |
| `identity_mat3() -> tuple` | Returns the 3×3 identity matrix. |
| `identity_mat4() -> tuple` | Returns the 4×4 identity matrix. |
| `dot2(a: tuple, b: tuple) -> float` | 2D dot product. |
| `dot3(a: tuple, b: tuple) -> float` | 3D dot product. |
| `dot4(a: tuple, b: tuple) -> float` | 4D dot product. |

---

## 8. `std.collections` (`std/collections.hd`)

Higher-order type descriptor procedures and collection struct constructors.

### Type Descriptor Procedures

| Procedure | Returns |
| --- | --- |
| `List(T: string) -> string` | `"List(${T})"` |
| `Map(K: string, V: string) -> string` | `"Map(${K}, ${V})"` |
| `Set(T: string) -> string` | `"Set(${T})"` |
| `Option(T: string) -> string` | `"Option(${T})"` |
| `Pair(A: string, B: string) -> string` | `"Pair(${A}, ${B})"` |

### Value Constructors

| Procedure | Returns |
| --- | --- |
| `list_new(items: any, count: int) -> struct` | `(items = items, len = count, cap = count)` |
| `map_new(entries: any, count: int) -> struct` | `(entries = entries, len = count)` |
| `option_some(val: any) -> struct` | `(has_value = true, value = val)` |
| `option_none() -> struct` | `(has_value = false, value = ())` |
| `pair(first: any, second: any) -> struct` | `(first = first, second = second)` |

---

## 9. `std.time` (`std/time.hd`)

Monotonic clock wrapper via Linux amd64 `SYS_clock_gettime` (`228`).

### Constants

| Constant | Value |
| --- | --- |
| `SYS_CLOCK_GETTIME` | `228` |
| `CLOCK_MONOTONIC` | `1` |

### Procedures

| Procedure | Description |
| --- | --- |
| `monotonic_ns() -> int` | Returns current `CLOCK_MONOTONIC` timestamp in nanoseconds. |

---

## 10. `std.rand` (`std/rand.hd`)

Cryptographic randomness via Linux amd64 `SYS_getrandom` (`318`).

### Constants

| Constant | Value |
| --- | --- |
| `SYS_GETRANDOM` | `318` |

### Procedures

| Procedure | Description |
| --- | --- |
| `rand_u64() -> int` | Reads 8 random bytes from the kernel and returns them as a 64-bit integer. |
| `rand_f32() -> float` | Maps 24 random bits uniformly into `[0.0, 1.0)`. |

---

## 11. `std.build` (`std/build.hd`)

Compile-time linking helpers for `build { ... }` blocks and comptime expressions.

| Procedure | Description |
| --- | --- |
| `link_shared(name: string) -> int` | Wraps `link_lib(name)`. |
| `include_static(name: string)` | Wraps `include_lib(name)`. |

---

## 12. `std.compile` (`std/compile.hd`)

Multi-backend compilation helpers.

| Procedure | Description |
| --- | --- |
| `to_spirv(target: any, stage: string) -> struct` | Wraps `compile_spirv(target, stage)`. |
| `to_compute(target: any) -> struct` | Compiles `target` as a SPIR-V `"compute"` shader. |
| `to_vertex(target: any) -> struct` | Compiles `target` as a SPIR-V `"vertex"` shader. |
| `to_fragment(target: any) -> struct` | Compiles `target` as a SPIR-V `"fragment"` shader. |
| `to_x64(target: string) -> struct` | Wraps `compile_x64(target)`. |

---

## 13. `std.gpu` (`std/gpu.hd`)

High-level shader compilation and compute dispatch wrappers.

| Procedure | Description |
| --- | --- |
| `shader_compute(kernel: any) -> struct` | Wraps `compile_spirv(kernel, "compute")`. |
| `shader_vertex(kernel: any) -> struct` | Wraps `compile_spirv(kernel, "vertex")`. |
| `shader_fragment(kernel: any) -> struct` | Wraps `compile_spirv(kernel, "fragment")`. |
| `run_compute(shader: any, input: any) -> any` | Wraps `dispatch_compute(shader, input)`. |

---

## 14. `std.dynlib` (`std/dynlib.hd`)

Runtime dynamic library loading wrappers.

| Procedure | Description |
| --- | --- |
| `open(path: string) -> int` | Opens a shared library (`dynlib_open[path]`, propagating failure). |
| `sym(handle: int, name: string) -> int` | Resolves symbol address (`dynlib_sym[handle, name]`, propagating failure). |
| `close(handle: int)` | Closes a library handle (`dynlib_close(handle)`). |

---

## 15. `std.pthread` (`std/pthread.hd`)

POSIX threads and mutex bindings linked against `libc.so.6`.

### Link & Size Constants

- Links `"libc.so.6"` (`libc_thr`).
- `SIZEOF_PTHREAD_T = 8`, `SIZEOF_PTHREAD_MUTEX_T = 40`.
- Raw resolved symbols: `pthread_create_sym`, `pthread_join_sym`, `pthread_detach_sym`, `pthread_self_sym`, `pthread_mutex_init_sym`, `pthread_mutex_destroy_sym`, `pthread_mutex_lock_sym`, `pthread_mutex_unlock_sym`.

### Procedures

| Procedure | Description |
| --- | --- |
| `thread_spawn(fn_ptr: ptr, arg: ptr) -> ptr` | Spawns a thread running C-ABI function `fn_ptr(arg)` (use `proc_ptr` in x64); returns allocated `pthread_t*` or `0` on error. |
| `thread_join(tid: ptr) -> int` | Joins thread `tid`. |
| `thread_detach(tid: ptr) -> int` | Detaches thread `tid`. |
| `mutex_new() -> ptr` | Allocates and initializes a `pthread_mutex_t`. |
| `mutex_lock(mu: ptr)` | Locks mutex `mu`. |
| `mutex_unlock(mu: ptr)` | Unlocks mutex `mu`. |
| `mutex_free(mu: ptr)` | Destroys mutex `mu`. |

---

## 16. `std.sys.linux_amd64` (`std/sys/linux_amd64.hd`)

Complete Linux x86_64 system call table generated from `/usr/include/asm/unistd_64.h`.

- **386 constants** named `SYS_<name>` (e.g., `SYS_read = 0`, `SYS_write = 1`, ..., `SYS_mmap = 9`, `SYS_getpid = 39`, `SYS_exit = 60`, `SYS_clock_gettime = 228`, `SYS_getrandom = 318`, etc.).
- **386 matching wrapper procedures** named `sys_<name>(a1: int, a2: int, a3: int, a4: int, a5: int, a6: int) -> int`, each forwarding directly to `syscall(SYS_<name>, a1, a2, a3, a4, a5, a6)`.

---

## 17. `std.pulse` (`std/pulse.hd`)

PulseAudio client bindings generated from `/usr/include/pulse/{simple.h,sample.h,def.h,error.h}`.

- **Linked libraries:** `libpulse-simple.so.0` (`pa_simple_lib`), `libpulse.so.0` (`pa_lib`).
- **Constants:**
  - Sample formats: `PA_SAMPLE_U8` through `PA_SAMPLE_MAX`, `PA_SAMPLE_INVALID` (including `PA_SAMPLE_S16LE`, `PA_SAMPLE_FLOAT32LE`, etc.).
  - Context/stream states, flags, directions (`PA_STREAM_PLAYBACK`, `PA_STREAM_RECORD`, ...), seek modes (`PA_SEEK_*`), and error codes (`PA_ERR_*`).
- **Resolved C entry points:**
  - Simple API: `pa_simple_new`, `pa_simple_free`, `pa_simple_write`, `pa_simple_drain`, `pa_simple_read`, `pa_simple_get_latency`, `pa_simple_flush`.
  - Core API: `pa_strerror`, `pa_sample_spec_*`, `pa_channel_map_*`, `pa_cvolume_*`, `pa_sw_volume_*`, `pa_mainloop_*`, `pa_threaded_mainloop_*`, `pa_context_*`, `pa_stream_*`.
- **Helper Procedures:**

| Procedure | Description |
| --- | --- |
| `pa_make_sample_spec(format: int, rate: int, channels: int) -> ptr` | Allocates a 12-byte `pa_sample_spec` struct. |
| `pa_make_buffer_attr(maxlength: int, tlength: int, prebuf: int, minreq: int, fragsize: int) -> ptr` | Allocates a 20-byte `pa_buffer_attr` struct. |
| `pa_open_playback(app_name: ptr, stream_name: ptr, ss: ptr, attr: ptr, err_ptr: ptr) -> ptr` | Opens a `pa_simple` playback stream. |
| `pa_write(pa: ptr, buf: ptr, bytes: int, err_ptr: ptr) -> int` | Writes audio samples to a `pa_simple` stream. |
| `pa_drain(pa: ptr, err_ptr: ptr) -> int` | Waits until all queued samples have played. |
| `pa_close(pa: ptr)` | Frees a `pa_simple` stream. |

---

## 18. `std.wayland` (`std/wayland.hd`)

Wayland client and `xdg-shell` (stable) bindings generated from `wayland.xml` and `xdg-shell.xml`.

- **Linked library:** `libwayland-client.so.0` (`wl_lib`).
- **Core C entry points & interfaces:** `wl_display_*`, `wl_proxy_*`, `wl_event_queue_destroy`, `wl_log_set_handler_client`, and interface pointers (`wl_display_interface`, `wl_registry_interface`, `wl_compositor_interface`, `wl_shm_interface`, `wl_surface_interface`, `wl_seat_interface`, `wl_pointer_interface`, `wl_keyboard_interface`, `wl_touch_interface`, `wl_output_interface`, `wl_region_interface`, `wl_subcompositor_interface`, etc.).
- **Protocol constants:**
  - Core Wayland opcodes, event indices, versions, error codes, and `WL_SHM_FORMAT_*` pixel formats.
  - Stable `xdg-shell` constants (`XDG_WM_BASE_*`, `XDG_POSITIONER_*`, `XDG_SURFACE_*`, `XDG_TOPLEVEL_*`, `XDG_POPUP_*`).
  - Input button constants (`BTN_LEFT`, `BTN_RIGHT`, `BTN_MIDDLE`) and `WL_MARSHAL_FLAG_DESTROY`.
- **Helper Procedures:**
  - Fixed-point: `wl_fixed_to_double(f: int) -> float`, `wl_fixed_from_double(d: float) -> int`.
  - Display & event loop: `wl_connect`, `wl_disconnect`, `wl_roundtrip`, `wl_dispatch_pending`, `wl_flush`, `wl_get_fd`, `wl_prepare_read`, `wl_read_events`, `wl_cancel_read`.
  - Proxies & objects: `wl_add_listener`, `wl_destroy_proxy`, `wl_get_version`, `wl_get_registry`, `wl_registry_bind`, `wl_compositor_create_surface`, `wl_surface_commit`, `wl_seat_get_pointer`, `wl_seat_get_keyboard`, `wl_seat_get_touch`.

---

## 19. `std.vulkan` (`std/vulkan.hd`)

Full Vulkan 1.4 bindings generated from `/usr/share/vulkan/registry/vk.xml` and `libvulkan.so.1`.

- **Linked library:** `libvulkan.so.1` (`vk_lib`).
- **Constants & descriptors (~3,501 `const` declarations):**
  - API versions: `VK_API_VERSION_1_0` through `VK_API_VERSION_1_4`.
  - Vulkan API constants (`VK_TRUE`, `VK_FALSE`, `VK_MAX_*`, etc.), enum values (`VkImageLayout`, `VkFormat`, `VkStructureType`, `VkResult`, `VkPipelineBindPoint`, `VkDescriptorType`, etc.), and bitmask flags.
  - Struct field-layout descriptors (`Vk*` structs represented as Hashed struct literals mapping field names to C type strings).
  - Exported `libvulkan.so.1` function pointer symbols (`vkCreateInstance`, `vkCreateDevice`, `vkQueueSubmit`, `vkCmdDraw`, `vkQueuePresentKHR`, etc., resolved via `dynlib_sym`).
- **Helper Procedures:**

| Procedure | Description |
| --- | --- |
| `VK_MAKE_API_VERSION(variant: int, major: int, minor: int, patch: int) -> int` | Encodes a Vulkan packed API version integer. |
| `vk_load(name: string) -> int` | Resolves an exported symbol from `libvulkan.so.1`. |
| `vk_load_instance(instance: int, name: string) -> int` | Resolves an instance-level function via `vkGetInstanceProcAddr`. |
| `vk_load_device(device: int, name: string) -> int` | Resolves a device-level function via `vkGetDeviceProcAddr`. |
