**DISCLAIMER**

The implementation of the project have not been yet started. 
The idea is not yet fully solidified, some design decisions in the progress.

---

# The vision
## Three problems and a language
The *Hashed* project is supposed to solve three problems, and give you a nice programming language as a bonus.
The problems are: OS, application and infrastructure automation.

### OS automation
*Hashed* tries to fit in the OS automation niche (occupied currently by the shell and Python) by offering a good portion of convinience, simplicity and performance. 
The language will be intrepreted as well as complied, to execute just from the source file.
It will provide the libraries for the standard Linux services (e.g. Wayland, Pipewire, the network stack), and popular protocols and apps (e.g. SMTP, FPT, SSH).
The failure-driven control-flow system taken from [Verse](https://verselang.github.io/book/) is going to dramatically de-boilerplate proper error-handling.
To prove *Hashed* in OS automation, the *Hashed* project is going to realease, yet another, Linux package manager that uses *Hashed* for the builds.

### Application automation
By *application automation* we mean the build system, and the operations of the app (deployment, rollbacks, migrations). 
We want it possible to a developer code it all in *Hashed*, and place it one repo alongside the app codebase.
You would be able to use, being inside the repo, `thecliforthat build`, `thecliforthat deploy`, `thecliforthat migrate`, `thecliforthat test` (*test* is after *deploy* and *migrate*, because the best way to test, is in the production).
It would be cross-platform: Linux, Mac, Windows.
You would have all the tools you need, and just would not bother.

### Infrastructure automation
Some projects require more than one computer, so you have to have more than one computer infrastructure.
Even if your are not Google or something, you might want to have your Raspberry Pi automated.
With *Hashed* you would create a repo or a directory for your infrastructure project, and get a cool CLI tool to manage the infra by the directory (check out [Ansible](https://docs.ansible.com/projects/ansible/latest/index.html) btw).
You could set up different services, deploy/rollback/migrate them or whatever-have-you-defined them. 
*Hashed* would set it up via SSH or via USB (just for your Raspberry Pi), and even could send itself over the wire.
It would be able even to expose an API (maybe even a standard *Hashed* API), that your *Hashed* app automation could use to deploy/rollback/migrate/testonprod.

## The language
*Hashed* is going to be a statically-typed general-purpose programming language, inspired by [Verse](https://verselang.github.io/book/) by Epic.
It is going to be both intrepreted and complied, and it is going to have native support for serialization (functions included) and (cryptographic) hashing.
It is going to be able to be embedded in other programs.

## Application Ideas
### *HashedOS*
You could implement [NixOS](https://nixos.org/), just in Hashed.
You wouldn't need to create the whole stdenv, nor use a lot of shell.
*Hashed* is going to have an API for running [OCI](https://opencontainers.org/) containers in userspace (without Docker), so you can compile just for a normal [FHS](https://refspecs.linuxfoundation.org/FHS_3.0/fhs/index.html) OS.
It would be fast, because *Hashed* can be compiled.
### Soundboard
You could make a soundboard invoked by a keystroke.
You would have all the libs provided, so you wouldn't need to talk to Pipewire or Wayland yourself (or XKB or something; I don't know this stuff well).
You would be able to use *app automation* to install your program as a [SystemD](https://systemd.io/) service.
### Remotely Accesible Temperature Sensor
You could buy a RasberryPi, and a compatible temperature sensor, and use *infrastructure automation* to set up the Pi, and *application automation* to deploy the remote access service.
You could even write the service in *Hashed*, maybe only you would have to write the API for the sensor yourself in another language.
# Donate
If you would like to donate, here are two options: [a bank transfer](https://janstrakowski.github.io/jansdonations/) or [BuyMeACoffie](https://buymeacoffee.com/janstrakowski).
Thanks for the support.
