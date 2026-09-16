# WIP
**This project in not yet ready to use.**

**The README is written in a present tense but the development is still at the beginning.**

---

# About

*Hashed* is a cross-platform functional\* programming language for DevOPs.
It is designed to operate easily on the filesystem, pull artifacts from the internet,
set up artifact processing pipelines, cache artifacts, remotely control or setup machines
and more.
It supports multiple-thread execution and data structures with *product* and *sum* types, with built-in (cryptographic) hashing
and serialization.
It also uses a new approach, that every function also accepts an implicit argument besides the explicit,
and returns an extra implicit value.

The inspirations for this project were [Nix](nixos.org), [Guix](guix.gnu.org), [Bazel](bazel.build), [Python](python.org), and others.

\* the language has side-effects on IO.
# An Imagined Example
Downloading and building GNU *hello*:
```hashed
let c_dev_tools_ready_linux_root = stdlib.cached_file stdlib.build_dev_tools_root;
stdlib.containerbuild {
  src: stdlib.containerbuild.src.targz "https://ftp.gnu.org/gnu/hello/hello-2.12.tar.gz",
  overlays: c_dev_tools_ready_linux_root,
  cmd: "./configure && make && make install",
  output_location: "/usr/bin/hello",
}
```
Prints:
```
<path_to_the_workdir>/hello
```

Another example could be a pipeline that downloads software from a couple of repos on the Internet,
build them along with some self-written software, and puts it on a Raspberry Pi.
The language could detect when the Pi gets connected, provide status information, etc.
# Donate
If you would like to support me by donating some money, I have provided two options: [a bank transfer](https://janstrakowski.github.io/jansdonations/) or [BuyMeACoffie](https://buymeacoffee.com/janstrakowski).
I appreciate your support.
