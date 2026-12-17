# Status

**Work in Progress.**

This programming launguage is not yet available for use.

Currently the processes of design and implementation are going in parallel to make the preview version. See the sections below and [LANGUAGE.md](LANGUAGE.md) to get an idea of how it might look like.

## CLI Prototype
CLI handler is implemented partially:
```
hashed/src main ? ❯ ./hashed 
A path must be provided or --stdin option to pass stdin.

hashed/src main ? ✗ ./hashed --stdin
Completed in 0.000008736s.

hashed/src main ? ❯ ./hashed -V
Hashed compiler v0.1.0.

hashed/src main ? ❯ ./hashed --version
Hashed compiler v0.1.0.

hashed/src main ? ❯ ./hashed --help
usage: hashed [-h|--help] [-V|--version] [--stdin] [--utf8] [--utf16] [--utf32] [--le] [--be] [path]

The Hashed programming language compiler v0.1.0.

Options:
  --stdin        stdin is passed instead of a file
  -h, --help     shows this help message and exits
  -V, --version  shows the compiler version

hashed/src main ? ❯ ./hashed abc.hashed
Completed in 0.000008987s.

hashed/src main ? ❯ HASHED_PRINT_INPUT_INFO=1 ./hashed --stdin --utf16
---INPUTS---
Encoding: UTF16, little-endian.
Source: STDIN.
------------
Completed in 0.000028033s.

hashed/src main ? ❯ HASHED_PRINT_INPUT_INFO=1 ./hashed --stdin --utf32 --be
---INPUTS---
Encoding: UTF32, big-endian.
Source: STDIN.
------------
Completed in 0.000035928s.

hashed/src main ? ❯ 
```
### Try It Yourself
You need [Goose](https://aardappel.github.io/goose/index.html) installed. Currently only Linux is supported.

1. Clone this repo.
2. From the inside run `goose build src/main.goose`.
3. Run `src/main <CLI ARGS>`.

Passing `--help` or `-h` shows the help.

---

# Hashed

## File is a Block of Expressions
```hashed
// This just may be a file
const a = 3;
const b = 7 * 4;
print("The sum is ${a+b}.");
```

## Expressions have Return Value
```hashed
// Prints "Hello, World!" and returs 7
const ret = {
  print("Hello, World!");
  7;
};
```

## Metaprogramming through Compile Time Code
```hashed
const lookup_table = !gen_lookup_table_1();
```

## Type System Integration with Compile Time Code
```hashed
// A type is an entry in the type registry, tracked by an index
! const blank_type = regtype(name = "blank");
// Prints the index, for example 0.
! print(blank_type);
proc blank -> int {
  assert false;
}
```

## Code instead of Generics
```hashed
var stringkv : map(string, string);
```

## Specification
[LANGUAGE.md](LANGUAGE.md).
## License
MIT ([LICENSE.txt](LICENSE.txt)).
## Donate
[DONATIONS.md](DONATIONS.md).

---

And btw this project is developed on ArchLinux.
