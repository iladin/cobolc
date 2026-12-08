// A small WASI preview1 for the browser: just enough for wasi-libc, for
// libcob (GnuCOBOL's runtime) and therefore for everything above it, which on
// this site means C compiled to COBOL compiled to C compiled to WebAssembly.
//
// Files live in memory: { "freedoom1.wad": Uint8Array, ... }. The working
// directory "." is preopened as fd 3. Anything not implemented returns ENOSYS
// and says so on the console: if DOOM asks for something odd, we want to know.

export class Exit extends Error {
  constructor(code) { super(`exit(${code})`); this.code = code; }
}

const E = { SUCCESS: 0, BADF: 8, EXIST: 20, INVAL: 28, ISDIR: 31, NOENT: 44, NOSYS: 52, NOTDIR: 54, SPIPE: 70 };
const FT = { CHAR: 2, DIR: 3, FILE: 4 };
const enc = new TextEncoder(), dec = new TextDecoder();

export class WASI {
  constructor({ args = ["prog"], env = {}, files = {}, stdout = () => {}, stderr = () => {}, stdin = null } = {}) {
    this.args = args;
    this.env = Object.entries(env).map(([k, v]) => `${k}=${v}`);
    this.files = new Map(Object.entries(files).map(([k, v]) => [k, { data: v, size: v.length }]));
    this.out = { 1: stdout, 2: stderr };
    this.stdin = stdin;            // Uint8Array or null
    this.stdinPos = 0;
    this.fds = new Map([[0, { kind: "stdio" }], [1, { kind: "stdio" }], [2, { kind: "stdio" }], [3, { kind: "dir" }]]);
    this.nextFd = 4;
    this.memory = null;
    this.calls = new Map();        // syscall -> count, for the curious (and for the page)
  }

  file(name) { const f = this.files.get(name); return f ? f.data.subarray(0, f.size) : null; }

  get view() { return new DataView(this.memory.buffer); }
  get bytes() { return new Uint8Array(this.memory.buffer); }
  str(ptr, len) { return dec.decode(this.bytes.subarray(ptr, ptr + len)); }
  norm(p) { while (p.startsWith("./")) p = p.slice(2); if (p.startsWith("/")) p = p.slice(1); return p; }

  iovs(ptr, n) {
    const v = this.view, out = [];
    for (let i = 0; i < n; i++) out.push([v.getUint32(ptr + 8 * i, true), v.getUint32(ptr + 8 * i + 4, true)]);
    return out;
  }

  grow(f, need) {
    if (need <= f.data.length) return;
    const d = new Uint8Array(Math.max(need, f.data.length * 2, 4096));
    d.set(f.data.subarray(0, f.size));
    f.data = d;
  }

  filestat(ptr, type, size) {
    const v = this.view;
    for (let i = 0; i < 64; i += 8) v.setBigUint64(ptr + i, 0n, true);
    v.setUint8(ptr + 16, type);
    v.setBigUint64(ptr + 24, 1n, true);
    v.setBigUint64(ptr + 32, BigInt(size), true);
  }

  imports() {
    const w = this;
    const count = (name, fn) => (...a) => { w.calls.set(name, (w.calls.get(name) || 0) + 1); return fn(...a); };
    const impl = {
      args_sizes_get(argc, size) {
        w.view.setUint32(argc, w.args.length, true);
        w.view.setUint32(size, w.args.reduce((n, a) => n + enc.encode(a).length + 1, 0), true);
        return E.SUCCESS;
      },
      args_get(argv, buf) { return w.strings(w.args, argv, buf); },
      environ_sizes_get(n, size) {
        w.view.setUint32(n, w.env.length, true);
        w.view.setUint32(size, w.env.reduce((s, a) => s + enc.encode(a).length + 1, 0), true);
        return E.SUCCESS;
      },
      environ_get(envp, buf) { return w.strings(w.env, envp, buf); },
      clock_res_get(id, res) { w.view.setBigUint64(res, 1000n, true); return E.SUCCESS; },
      clock_time_get(id, precision, time) {
        const ns = id === 0 ? BigInt(Date.now()) * 1000000n : BigInt(Math.round(performance.now() * 1e6));
        w.view.setBigUint64(time, ns, true);
        return E.SUCCESS;
      },
      fd_write(fd, iovs, n, nwritten) {
        let total = 0;
        const f = w.fds.get(fd);
        if (!f) return E.BADF;
        for (const [p, len] of w.iovs(iovs, n)) {
          const chunk = w.bytes.slice(p, p + len);
          if (f.kind === "stdio") (w.out[fd] || (() => {}))(chunk);
          else if (f.kind === "file") {
            const pos = f.append ? f.file.size : f.pos;
            w.grow(f.file, pos + len);
            f.file.data.set(chunk, pos);
            f.pos = pos + len;
            f.file.size = Math.max(f.file.size, f.pos);
          } else return E.BADF;
          total += len;
        }
        w.view.setUint32(nwritten, total, true);
        return E.SUCCESS;
      },
      fd_read(fd, iovs, n, nread) {
        const f = w.fds.get(fd);
        if (!f) return E.BADF;
        let total = 0;
        for (const [p, len] of w.iovs(iovs, n)) {
          let src;
          if (f.kind === "stdio" && fd === 0) {
            src = w.stdin ? w.stdin.subarray(w.stdinPos, w.stdinPos + len) : new Uint8Array(0);
            w.stdinPos += src.length;
          } else if (f.kind === "file") {
            src = f.file.data.subarray(f.pos, Math.min(f.pos + len, f.file.size));
            f.pos += src.length;
          } else return E.BADF;
          w.bytes.set(src, p);
          total += src.length;
          if (src.length < len) break;
        }
        w.view.setUint32(nread, total, true);
        return E.SUCCESS;
      },
      fd_pread(fd, iovs, n, offset, nread) {
        const f = w.fds.get(fd);
        if (!f || f.kind !== "file") return E.BADF;
        const save = f.pos; f.pos = Number(offset);
        const r = impl.fd_read(fd, iovs, n, nread); f.pos = save; return r;
      },
      fd_seek(fd, offset, whence, newoff) {
        const f = w.fds.get(fd);
        if (!f) return E.BADF;
        if (f.kind !== "file") return E.SPIPE;
        const base = whence === 0 ? 0 : whence === 1 ? f.pos : f.file.size;
        const pos = base + Number(offset);
        if (pos < 0) return E.INVAL;
        f.pos = pos;
        w.view.setBigUint64(newoff, BigInt(pos), true);
        return E.SUCCESS;
      },
      fd_tell(fd, off) {
        const f = w.fds.get(fd);
        if (!f || f.kind !== "file") return E.BADF;
        w.view.setBigUint64(off, BigInt(f.pos), true);
        return E.SUCCESS;
      },
      fd_close(fd) { return w.fds.delete(fd) ? E.SUCCESS : E.BADF; },
      fd_sync() { return E.SUCCESS; },
      fd_datasync() { return E.SUCCESS; },
      fd_advise() { return E.SUCCESS; },
      fd_allocate() { return E.SUCCESS; },
      fd_fdstat_set_flags() { return E.SUCCESS; },
      fd_fdstat_get(fd, ptr) {
        const f = w.fds.get(fd);
        if (!f) return E.BADF;
        const v = w.view;
        v.setUint8(ptr, f.kind === "stdio" ? FT.CHAR : f.kind === "dir" ? FT.DIR : FT.FILE);
        v.setUint16(ptr + 2, f.append ? 1 : 0, true);
        v.setBigUint64(ptr + 8, 0xffffffffffffffffn, true);
        v.setBigUint64(ptr + 16, 0xffffffffffffffffn, true);
        return E.SUCCESS;
      },
      fd_filestat_get(fd, ptr) {
        const f = w.fds.get(fd);
        if (!f) return E.BADF;
        if (f.kind === "file") w.filestat(ptr, FT.FILE, f.file.size);
        else w.filestat(ptr, f.kind === "dir" ? FT.DIR : FT.CHAR, 0);
        return E.SUCCESS;
      },
      fd_filestat_set_size(fd, size) {
        const f = w.fds.get(fd);
        if (!f || f.kind !== "file") return E.BADF;
        w.grow(f.file, Number(size)); f.file.size = Number(size);
        return E.SUCCESS;
      },
      fd_prestat_get(fd, ptr) {
        if (fd !== 3) return E.BADF;
        w.view.setUint8(ptr, 0);
        w.view.setUint32(ptr + 4, 1, true);
        return E.SUCCESS;
      },
      fd_prestat_dir_name(fd, ptr, len) {
        if (fd !== 3) return E.BADF;
        w.bytes.set(enc.encode(".").subarray(0, len), ptr);
        return E.SUCCESS;
      },
      path_open(dirfd, dirflags, path, pathLen, oflags, rb, ri, fdflags, fdOut) {
        const name = w.norm(w.str(path, pathLen));
        if (name === "" || name === ".") {
          const fd = w.nextFd++; w.fds.set(fd, { kind: "dir" });
          w.view.setUint32(fdOut, fd, true); return E.SUCCESS;
        }
        let file = w.files.get(name);
        if (!file) {
          if (!(oflags & 1)) return E.NOENT;
          file = { data: new Uint8Array(0), size: 0 };
          w.files.set(name, file);
        } else if (oflags & 4) return E.EXIST;
        if (oflags & 2) return E.NOTDIR;
        if (oflags & 8) file.size = 0;
        const fd = w.nextFd++;
        w.fds.set(fd, { kind: "file", file, pos: 0, append: !!(fdflags & 1), name });
        w.view.setUint32(fdOut, fd, true);
        if (w.onopen) w.onopen(name);
        return E.SUCCESS;
      },
      path_filestat_get(fd, flags, path, pathLen, ptr) {
        const name = w.norm(w.str(path, pathLen));
        if (name === "" || name === ".") { w.filestat(ptr, FT.DIR, 0); return E.SUCCESS; }
        const f = w.files.get(name);
        if (!f) return E.NOENT;
        w.filestat(ptr, FT.FILE, f.size);
        return E.SUCCESS;
      },
      path_unlink_file(fd, path, pathLen) {
        return w.files.delete(w.norm(w.str(path, pathLen))) ? E.SUCCESS : E.NOENT;
      },
      path_rename(fd, p1, l1, fd2, p2, l2) {
        const a = w.norm(w.str(p1, l1)), b = w.norm(w.str(p2, l2));
        const f = w.files.get(a);
        if (!f) return E.NOENT;
        w.files.delete(a); w.files.set(b, f);
        return E.SUCCESS;
      },
      path_create_directory() { return E.SUCCESS; },
      path_readlink() { return E.INVAL; },          // nothing here is a symlink
      random_get(buf, len) {
        for (let i = 0; i < len; i += 65536) crypto.getRandomValues(w.bytes.subarray(buf + i, buf + Math.min(len, i + 65536)));
        return E.SUCCESS;
      },
      sched_yield() { return E.SUCCESS; },
      proc_exit(code) { throw new Exit(code); },
    };
    const counted = {};
    for (const [k, f] of Object.entries(impl)) counted[k] = count(k, f);
    return {
      wasi_snapshot_preview1: new Proxy(counted, {
        get(t, name) {
          if (name in t) return t[name];
          return (...a) => { console.warn(`WASI ${String(name)}(${a.join(", ")}): not implemented here (ENOSYS)`); return E.NOSYS; };
        },
      }),
    };
  }

  strings(list, ptrs, buf) {
    const v = this.view;
    list.forEach((s, i) => {
      const b = enc.encode(s + "\0");
      v.setUint32(ptrs + 4 * i, buf, true);
      this.bytes.set(b, buf);
      buf += b.length;
    });
    return E.SUCCESS;
  }
}
