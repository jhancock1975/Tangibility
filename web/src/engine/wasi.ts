// Minimal WASI preview1 shim for the Swift reactor: console output, clocks, randomness, and
// "no such thing" for everything else (the engine touches no files).

const ENOSYS = 52, EBADF = 8, ESUCCESS = 0;

export function wasiImports(module: WebAssembly.Module, getMemory: () => WebAssembly.Memory) {
  const dv = () => new DataView(getMemory().buffer);
  const u8 = () => new Uint8Array(getMemory().buffer);
  const dec = new TextDecoder();
  const lineBuf: Record<number, string> = { 1: '', 2: '' };

  const impl: Record<string, (...a: any[]) => number | void> = {
    args_sizes_get(argc: number, size: number) { dv().setUint32(argc, 0, true); dv().setUint32(size, 0, true); return ESUCCESS; },
    args_get() { return ESUCCESS; },
    environ_sizes_get(count: number, size: number) { dv().setUint32(count, 0, true); dv().setUint32(size, 0, true); return ESUCCESS; },
    environ_get() { return ESUCCESS; },
    clock_res_get(_id: number, out: number) { dv().setBigUint64(out, 1000n, true); return ESUCCESS; },
    clock_time_get(id: number, _prec: bigint, out: number) {
      // 0 realtime, 1 monotonic, others: process/thread cpu time approximated by monotonic.
      const ms = id === 0 ? Date.now() : performance.now();
      dv().setBigUint64(out, BigInt(Math.floor(ms * 1e6)), true);
      return ESUCCESS;
    },
    random_get(ptr: number, len: number) {
      const a = new Uint8Array(getMemory().buffer, ptr, len);
      for (let i = 0; i < len; i += 65536) crypto.getRandomValues(a.subarray(i, Math.min(len, i + 65536)));
      return ESUCCESS;
    },
    fd_write(fd: number, iovs: number, iovsLen: number, nwritten: number) {
      if (fd !== 1 && fd !== 2) return EBADF;
      const d = dv(); let total = 0, text = '';
      for (let i = 0; i < iovsLen; i++) {
        const p = d.getUint32(iovs + i * 8, true), l = d.getUint32(iovs + i * 8 + 4, true);
        text += dec.decode(u8().subarray(p, p + l), { stream: true }); total += l;
      }
      lineBuf[fd] += text;
      const lines = lineBuf[fd].split('\n'); lineBuf[fd] = lines.pop() ?? '';
      for (const l of lines) (fd === 2 ? console.warn : console.log)('[engine]', l);
      d.setUint32(nwritten, total, true);
      return ESUCCESS;
    },
    fd_read(_fd: number, _iovs: number, _n: number, nread: number) { dv().setUint32(nread, 0, true); return ESUCCESS; },
    fd_close() { return ESUCCESS; },
    fd_sync() { return ESUCCESS; },
    fd_fdstat_get(fd: number, out: number) {
      if (fd > 2) return EBADF;
      const d = dv(); d.setUint8(out, 2); d.setUint16(out + 2, 0, true); d.setBigUint64(out + 8, 0n, true); d.setBigUint64(out + 16, 0n, true);
      return ESUCCESS;
    },
    fd_prestat_get() { return EBADF; },
    fd_prestat_dir_name() { return EBADF; },
    fd_seek() { return 70; /* ESPIPE */ },
    sched_yield() { return ESUCCESS; },
    proc_exit(code: number) { throw new Error(`engine exited with code ${code}`); },
  };

  const wasi: Record<string, (...a: any[]) => number | void> = {};
  for (const imp of WebAssembly.Module.imports(module)) {
    if (imp.module === 'wasi_snapshot_preview1') wasi[imp.name] = impl[imp.name] ?? (() => ENOSYS);
  }
  return { wasi_snapshot_preview1: wasi } as WebAssembly.Imports;
}
