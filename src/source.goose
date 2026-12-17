struct Source {
  block: u8[],
  module_path: u8[][],
  cursor: int,
  utf: int,
  endian: int,
}

enum Input {
  Stdin,
  Path { path: u8[] },
}

fn load(input: Input, module_path: u8[][], utf: int, endian: int) -> Source {

}
