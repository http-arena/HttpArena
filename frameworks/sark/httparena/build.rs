use std::io;

fn main() -> io::Result<()> {
    sark_grpc_build::compile_protos("src/benchmark.proto")
}
