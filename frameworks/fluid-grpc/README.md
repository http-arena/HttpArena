# Fluid gRPC

This x86-64 Linux entry serves the cleartext unary GetSum profile on port 8080.
Fluid implements the protobuf, gRPC, HPACK, and HTTP/2 layers. The server uses a
process per connection and accepts up to 100 concurrent streams per connection.

The build input is textual LLVM IR generated from Fluid. It contains the handler,
protocol stack, and reachable runtime code in one module. The Dockerfile compiles
that module with Clang 23.1.6 using the included LLVM instrumentation profile
and statically links musl. The profile was collected on x86-64 by serving
6.1 million GetSum requests at stream depths of 1, 48, and 100. Rebuilding the container
requires only the files in this directory and the public Alpine packages.

From the HttpArena checkout, run `./scripts/validate.sh fluid-grpc`.
