**Work in progress**

This programming language project is still in its early stages. 

I'm going to start the implementation soon but for now I'm writing a sort of specification draft to lay out the core design. The shape is going to change in the future, almost certainly.

The name *Hashed* is just a codename for now, and also may change later.

The examples below are conceptual. I'm currently designing the syntax, so it's not the point when I know things like that.

---

# Hashed
*Hashed* is a general-purpose compiled programming language with a focus on simplicity and flexible compile-time-code driven metaprogramming system. 

## *Everything is an expression*
All constructs (blocks, *ifs*, loops, breaks, types, entire source files) are expressions. 

```hashed
// A source file is by default a list of expressions executed sequentially (like a block)
const world = "World";
println("Hello, ${world}");
```

```hashed
// A block is expressions executed sequentially, returning the last expression's value
const abc = {
  println("Hi!");
  1+2;
};
println("${abc}");
// Prints 3.
```

```hashed
// Types are expressions as well, only executed at compile time
// Btw, types are assigned only though type inference (that's why there's a cast)
const list = (list{int}) {1, 2, 3};
// list{} is a function invoked at compile-time
```

## Types are sets of attributes
Types are sets of string names mapped to type. A type with its named is called an attribute.

A type is a subtype of something, if it contains all the required attributes. For example a type is an *int* if it contains `is_int: logic` attribute.
## Compile-Time Value Substitutions
```hashed
// You can precomputed values at compile-time and subsititute them with [...] syntax
send_message([base64_encode{"Bob has a cat."})]);
```
## *Build* Blocks
The build system is built-in in the language. Use a *build* block to override the default *source file as the program* behavior and specify it yourself.
```hashed
const entrypoint = (proc{(), ()}) println("Hello, World!");

build {
  println("Building the app...");
  const compiled = compile(entrypoint);
  if (flags.contains{"run"}) {
    run{compiled};
  }
}
```
## Specification
It's not finished yet but you can see what's currently there in [LANGUAGE.md](LANGUAGE.md).
## License
[MIT](LICENSE.txt).
## Donate
See [DONATIONS.md](DONATIONS.md).
