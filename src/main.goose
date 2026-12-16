import os;

let version = "0.1.0";

fn basename(path: string) -> string {
  var start = 0;
  var i = 0;
  while i < path.len {
    if path[i] == '/' {
      start = i + 1;
    }
    i = i + 1;
  }
  return path[start..path.len];
}

fn print_usage(binary: string) {
  print("usage: ", binary, " [-h|--help] [-V|--version]");
}

fn print_help(binary: string) {
  print_usage(binary);
  print("");
  print("The Hashed programming language compiler v", version, ".");
  print("");
  print("Options:");
  print("  -h, --help     shows this help message and exists");
  print("  -V, --version  shows the compiler version");
}

fn print_version() {
  print("Hashed compiler v", version, ".");
}

fn main() {
  let args = args();
  let binary = if args.len > 0 { basename(args[0]) } else { "hashed" };
  var positional_only = false;

  var i = 1;
  while i < args.len {
    let arg = args[i];

    if !positional_only && arg == "--" {
      positional_only = true;
      i = i + 1;
      continue;
    }

    if !positional_only && (arg == "-h" || arg == "--help") {
      print_help(binary);
      exit(0);
    }

    if !positional_only && (arg == "-V" || arg == "--version") {
      print_version();
      exit(0);
    }

    if !positional_only && arg.len > 1 && arg[0] == '-' {
      write_stderr(str("Unknown option: ", arg, "\n"));
      print_usage(binary);
      exit(2);
    }

    i = i + 1;
  }

  print("Hello!");
}
