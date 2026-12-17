import os;

let version = "0.1.0";

fn basename(path: string) -> string {
  var n = 0;
  while path.len > n && path[path.len - n - 1] == '/' {
    n = n + 1;
  }
  var m = 0;
  while path.len > n + m && path[path.len - n - m - 1] != '/' {
    m = m + 1;
  }
  assert(n != 0 || m != 0);
  guard n == 0 || m > 0 else {
    return "/";
  }
  return path[path.len - m - n .. path.len - n];
}

fn print_usage(binary: string) {
  print("usage: ", binary, " [-h|--help] [-V|--version] [--stdin] [--utf8] [--utf16] [--utf32] [--le] [--be] [path]");
}

fn print_help(binary: string) {
  print_usage(binary);
  print("");
  print("The Hashed programming language compiler v", version, ".");
  print("");
  print("Options:");
  print("  --stdin        stdin is passed instead of a file");
  print("  -h, --help     shows this help message and exits");
  print("  -V, --version  shows the compiler version");
}

fn print_version() {
  print("Hashed compiler v", version, ".");
}

fn format_ns(time: i64) -> u8[>..] {
  let minutes = time / 60000000000;
  let seconds = (time % 60000000000) / 1000000000;
  let nanos = time % 1000000000;
  var result: u8[>..] = [];
  if minutes != 0 {
    format_int(result, minutes, 10, 0, ' ');
    result.append("m ");
  }
  format_int(result, seconds, 10, 0, ' ');
  result.append(".");
  format_int(result, nanos, 10, 9, '0');
  result.append("s");
  return result;
}

fn main() {
  let start_ns = clock_ns();

  let args = args();
  guard args.len > 0 else {
    write_stderr("argc is zero.\n");
    exit(2);
  }
  guard args[0].len != 0 else {
    write_stderr("argv[0] cannot be an empty string.\n");
    exit(2);
  }
  let binary = basename(args[0]);

  var path = "";
  var stdin = false;
  var utf = 0;
  var endian = 0;
  var pos_only = false;
  var pos = 0;
  var i = 1;
  while i < args.len {
    let arg = args[i];

    if !pos_only && arg == "--" {
      pos_only = true;
      i = i + 1;
      continue;
    }

    if !pos_only && arg == "--stdin" {
      stdin = true;
      i = i + 1;
      continue;
    }

    if !pos_only && (arg == "--utf8" || arg == "--utf16" || arg == "--utf32") {
      if arg == "--utf8" {
        guard utf == 0 || utf == 8 else {
          write_stderr("You cannot pass multiple --utfn flags with different n.\n");
          exit(2);
        }
        utf = 8;
      } else if arg == "--utf16" {
        guard utf == 0 || utf == 16 else {
          write_stderr("You cannot pass multiple --utfn flags with different n.\n");
          exit(2);
        }
        utf = 16;
      } else {
        guard utf == 0 || utf == 32 else {
          write_stderr("You cannot pass multiple --utfn flags with different n.\n");
          exit(2);
        }
        utf = 32;
      }
      i = i + 1;
      continue;
    }

    if !pos_only && (arg == "--be" || arg == "--le") {
      if arg == "--be" {
        guard endian != -1 else {
          write_stderr("You cannot declare --be and --le at the same time.\n");
          exit(2);
        }
        endian = 1;
      } else {
        guard endian != 1 else {
          write_stderr("You cannot declare --be and --le at the same time.\n");
          exit(2);
        }
        endian = -1;
      }
      i = i + 1;
      continue;
    }

    if !pos_only && (arg == "-h" || arg == "--help") {
      print_help(binary);
      exit(0);
    }

    if !pos_only && (arg == "-V" || arg == "--version") {
      print_version();
      exit(0);
    }

    if !pos_only && arg.len >= 1 && arg[0] == '-' {
      write_stderr(str("Unknown option: ", arg, "\n"));
      print_usage(binary);
      exit(2);
    }

    if pos == 0 {
      path = arg;
      i = i + 1;
      pos = pos + 1;
      continue;
    }

    if pos > 0 {
      write_stderr("Too many arguments.\n");
      print_usage(binary);
      exit(2);
    }

    assert(false);
  }

  guard path.len > 0 || stdin else {
    write_stderr("A path must be provided or --stdin option to pass stdin.\n");
    exit(2);
  }
  guard !stdin || path.len == 0 else {
    write_stderr("If --stdin is passed, you are not able to pass an extra path.\n");
    exit(2);
  }
  if utf == 0 {
    utf = 8;
  }
  guard utf != 8 || endian == 0 else {
    write_stderr("You can pass neither --be nor --le when declaring UTF8 input.\n");
    exit(2);
  }
  if utf != 8 && endian == 0 {
    endian = -1;
  }

  var env_buf: u8[>..] = [];
  if env("HASHED_PRINT_INPUT_INFO", env_buf) { block {
    print("---INPUTS---");
    guard env_buf == "1" || env_buf == "0" else {
      write_stderr("If HASHED_PRINT_INPUT_INFO is set, it must be either 0 or 1.\n");
      exit(2);
    }
    guard env_buf == "1" else {
      break;
    }
    if utf == 8 {
      print("Encoding: UTF8.");
    } else {
      print(str("Encoding: UTF", utf, ", ", if endian == 1 { "big-endian" } else { "little-endian" }, "."));
    }
    if stdin {
      print("Source: STDIN.");
    } else {
      print(str("Source: ", path, "."));
    }
    print("------------");
  }}

  let stop_ns = clock_ns();
  print(str("Completed in ", format_ns(stop_ns - start_ns), "."))
}
