**DISCLAIMER**

This is still an idea for a project, not a project: nothing has been implemented yet.

---

# About Project
*Hashed* is going to be a general purpose programming language. 
The idea is to start with machine instructions (assembly), and build on top consequent layers of abtraction (call convention, memory data structures, then OOP, meta-programming), not giving up the programmer's control.

It won't enforce just *one way of doing something* but will let the programmer choose between different conventions, ABIs, etc. (but so lay on him or her the responsibility of the pieces working together).
It targets code that needs to be performant, yet will try to deliver you from boilerplate, reasonably, and not try to make you think in one way that *you are supposed to*.

## Simplicity
*Hashed* will try to be *stupid simple*. I have not though yet what it will mean for *Hashed* but I take C++ as a negative example.

It does not touch only the language, for example I want apply the rule to the build system. 
I'm not going to make some inclusion system like C but neither invent a new build system like Zig. 
I'll probably base that on directories, which Odin already does.

## Integration
I want *Hashed* to be a language that easily integrate into things.
I want to achieve that with a rich, well-designed standard library, and by allowing the community to write their own stuff easily.

Although I do not want AI contributions to this project, am absolutely open to make the language LLM-friendly.
I though about a special compiling profile, that is very strict and requires suppressions with explainations for more risky actions.

# Donate
If you want to financially support me doing this project you can donate with [a bank transfer](https://janstrakowski.github.io/jansdonations/) or [BuyMeACoffie](https://buymeacoffee.com/janstrakowski).

Theese funds will buy me spending more time on this project.
