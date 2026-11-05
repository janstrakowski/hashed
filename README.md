This programming language project has no implementation at this point.

The syntax shown is just an example of how it might look in the future, not the final version.

---

*Hashed* is a general-purpose compiled statically, and strongly, typed programming language that builds comfortable layers of abstraction ground-up from assembly.

## "Hello World" layers of abstraction
### Assembly
```
# "Hello World" in assembly for x86_64
# The assembly program is from https://dev.to/sfundomhlungu/how-to-say-hello-world-in-x86-assembly-2bpm.
elf64 executable = link(object);
let object = elf64 object {
  section msg = "Hello, World!\n";
  section text {
    global symbol start {
      movl 4 eax;
      movl 1 ebx;
      movl msg ecx;
      movl length(msg) edx;
      int hex 80;

      movl 1 eax;
      xorl ebx ebx;
      int hex 80;
    }
  }
}
```
### Functions
}
elf64 executable = link(object);
let object = elf64 object {
  entrypoint procedure()
}
# Vision

## Philosophy

*Hashed* aims to be a compiled, strongly statically typed language that handles both high-level abstraction and fine-grained low-level control.

The core idea is to start from machine-level concepts (the language effectively includes an assembly dialect) and then systematically build higher-level abstractions on top of them: stack management, functions (with calling conventions), pointers, data structures, and metaprogramming.

## Design directions

### Expression-oriented control flow (inspired by Verse)

Instead of the classic statement/expression split and boolean conditions, *Hashed* will treat everything as an expression that can fail. Control-flow constructs (such as `if`) will succeed or fail based on whether their condition expressions succeed or fail. This approach takes its cues from Verse.

### Deliberate simplicity

New language features will be added carefully and only when they clearly pull their weight. The goal is to avoid the gradual accumulation of complexity that has characterized some other languages.

### Integration-oriented standard library

The language is intended to play nicely with existing systems and tools. Over time, the standard library should provide solid support for common protocols and formats (HTTP, SSH, JSON, DBus, git, etc.).

### Directory-based build system

The build system will be based on directory hierarchy (similar in spirit to Odin). Code in the same directory is compiled together by default. The exact mechanics are still up in the air, but this is the intended direction.

# Roadmap

- Nail down the syntax
- Implement a prototype compiler (including the build system)

Working code will be merged to `main` once it exists.

# License

MIT; see the `LICENSE` file.

# Support

If you’d like to support development, you can do so via [bank transfer](https://janstrakowski.github.io/jansdonations/) or [Buy Me a Coffee](https://buymeacoffee.com/janstrakowski).
