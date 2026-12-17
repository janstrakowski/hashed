# Status

**Work in Progress.**

This programming launguage is not yet available for use. Neither any demos are available.

Currently the processes of design and implementation are going in parallel to make the preview version. See the sections below and [LANGUAGE.md](LANGUAGE.md) to get an idea of how it might look like.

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
