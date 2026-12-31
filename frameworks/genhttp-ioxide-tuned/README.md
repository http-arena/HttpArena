# genhttp-ioxide-tuned

The [`genhttp-ioxide`](../genhttp-ioxide) entry - [GenHTTP](https://github.com/genhttp/genhttp)
on its [ioxide](https://github.com/MDA2AV/ioxide) engine - compiled with
[Native AOT](https://genhttp.org/documentation/hosting/native-aot/). It uses the released GenHTTP 11.5
packages.

The endpoints are the ones of `genhttp-ioxide`, see its README for the routes and how they are
implemented. Native AOT has no reflection based serialization, so the JSON types are listed in a
`JsonSerializerContext` (`Model.cs`), and `/async-db` returns a named type instead of an anonymous one.

`/fortunes` is only served by this entry. The page is a Razor template (`Templates/FortunesPage.cshtml`),
compiled at build time by [RazorSlices](https://github.com/DamianEdwards/RazorSlices), which works with
Native AOT, and rendered straight into the response buffer.

## Settings other than the defaults

| Setting | Why |
|---|---|
| `PublishAot`, `OptimizationPreference=Speed` | Native code from the first request, without a JIT or tiering, and a smaller process |
| `IlcInstructionSet=x86-64-v3` | Compiles for AVX2, BMI and FMA. The default targets much older CPUs. The binary needs such a CPU to start |
| `ServerGarbageCollection`, `GarbageCollectionAdaptationMode=0` | Server GC without DATAS, which trades throughput for a smaller heap |
| `ConcurrentGarbageCollection=false` | No background collections, whose threads compete with the reactors |
| `InvariantGlobalization` | No ICU: nothing here depends on a culture |
| `Features=runtime-async=on` | The runtime suspends and resumes async methods itself, instead of compiler generated state machines |
| `TxKernelTls` | TLS records are encrypted by the kernel when sending, if its `tls` module is loaded on the host, in userspace otherwise. The server prints which at startup. TLS 1.3 only |
| `ReadTimeoutMs`, `SendTimeoutMs` = 10 s | Lets go of clients that send nothing or stop reading |
| `Rebalance`, every 750 ms | Busy reactors hand connections to idle ones within seconds rather than a minute |
| `WriteSlabSize` | Sized above the largest static file, so a file goes out in one flush |
| `MaxFrameSize` = 64 KiB (websocket) | Accepts frames of up to 64 KiB, the default is 16 KiB |
| `DoNotAllocateFrameData` (websocket) | Frames are read from the receive buffer, without a copy for each of them |

## Trade-off

GenHTTP generates code for webservice methods at run time, which Native AOT does not allow. The
methods are called through reflection instead.

## Build

The image is based on Ubuntu, as ioxide ships its native libraries for glibc only. `ioxide.pg` and
`ioxide.timer` must match the ioxide version `GenHTTP.Engine.Ioxide` depends on, so update them together.
