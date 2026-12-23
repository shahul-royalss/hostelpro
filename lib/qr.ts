/**
 * A QR code as an SVG path: byte mode, error correction level M, versions 1 to 40 (ISO/IEC 18004).
 * Written here because it is small and a payment page should not depend on one more package.
 * Checked against the `qr` package of the Android app: same modules for the same text and mask.
 */

/* Per version, 1 to 40, for level M: error correction codewords in a block, and number of blocks. */
const ECC = [10, 16, 26, 18, 24, 16, 18, 22, 22, 26, 30, 22, 22, 24, 24, 28, 28, 26, 26, 26, 26, ...Array<number>(19).fill(28)];
const BLOCKS = [
  1, 1, 1, 2, 2, 4, 4, 4, 5, 5, 5, 8, 9, 9, 10, 10, 11, 13, 14, 16, 17, 17, 18, 20, 21, 23, 25, 26, 28, 29, 31, 33, 35, 37, 38,
  40, 43, 45, 47, 49,
];

const MASKS: ((x: number, y: number) => boolean)[] = [
  (x, y) => (x + y) % 2 === 0,
  (_, y) => y % 2 === 0,
  (x) => x % 3 === 0,
  (x, y) => (x + y) % 3 === 0,
  (x, y) => (Math.floor(x / 3) + Math.floor(y / 2)) % 2 === 0,
  (x, y) => ((x * y) % 2) + ((x * y) % 3) === 0,
  (x, y) => (((x * y) % 2) + ((x * y) % 3)) % 2 === 0,
  (x, y) => (((x + y) % 2) + ((x * y) % 3)) % 2 === 0,
];

const bit = (value: number, i: number) => ((value >>> i) & 1) === 1;

/** Multiplication in GF(2^8) modulo 0x11d. */
function mul(a: number, b: number) {
  let z = 0;
  for (let i = 7; i >= 0; i--) z = (z << 1) ^ ((z >>> 7) * 0x11d) ^ (((b >>> i) & 1) * a);
  return z;
}

/** The Reed-Solomon codewords of one block. */
function ecc(data: number[], degree: number) {
  const divisor = [...Array<number>(degree - 1).fill(0), 1];
  let root = 1;
  for (let i = 0; i < degree; i++, root = mul(root, 2)) {
    for (let j = 0; j < degree; j++) divisor[j] = mul(divisor[j], root) ^ (divisor[j + 1] ?? 0);
  }
  const rest = Array<number>(degree).fill(0);
  for (const b of data) {
    const factor = b ^ (rest.shift() ?? 0);
    rest.push(0);
    divisor.forEach((d, i) => (rest[i] ^= mul(d, factor)));
  }
  return rest;
}

/** Where the small alignment squares sit, on both axes. */
function alignment(version: number) {
  if (version === 1) return [];
  const count = Math.floor(version / 7) + 2;
  const step = version === 32 ? 26 : Math.ceil((version * 4 + 4) / (count * 2 - 2)) * 2;
  return [6, ...Array.from({ length: count - 1 }, (_, i) => version * 4 + 10 - (count - 2 - i) * step)];
}

/** Data and error correction codewords that fit in a version. */
function capacity(version: number) {
  let modules = (16 * version + 128) * version + 64;
  if (version >= 2) {
    const n = Math.floor(version / 7) + 2;
    modules -= (25 * n - 10) * n - 55;
    if (version >= 7) modules -= 36;
  }
  return Math.floor(modules / 8);
}

/** Lower is easier to scan. */
function penalty(m: boolean[][]) {
  const size = m.length;
  const rows = m.map((r) => r.map(Number).join(""));
  const columns = m.map((_, x) => m.map((r) => Number(r[x])).join(""));
  let score = 0;
  for (const line of [...rows, ...columns]) {
    for (const run of line.match(/0{5,}|1{5,}/g) ?? []) score += run.length - 2;
    score += 40 * (line.match(/(?=00001011101|10111010000)/g) ?? []).length;
  }
  for (let y = 1; y < size; y++) {
    for (let x = 1; x < size; x++) if (m[y][x] === m[y][x - 1] && m[y][x] === m[y - 1][x] && m[y][x] === m[y - 1][x - 1]) score += 3;
  }
  const dark = rows.join("").replaceAll("0", "").length;
  return score + 10 * Math.floor(Math.abs(dark * 20 - size * size * 10) / (size * size));
}

/** The modules of a code, true for dark. `mask` is only for tests; left out, the best one is taken. */
export function qrModules(text: string, mask?: number): boolean[][] {
  const bytes = [...new TextEncoder().encode(text)];
  const lengthBits = (v: number) => (v < 10 ? 8 : 16);
  const dataSize = (v: number) => capacity(v) - ECC[v - 1] * BLOCKS[v - 1];
  let version = 1;
  while (version <= 40 && 4 + lengthBits(version) + bytes.length * 8 > dataSize(version) * 8) version++;
  if (version > 40) throw new Error("Too long for a QR code");

  // Mode, length, the text, an end mark, then padding.
  let bits = "0100" + bytes.length.toString(2).padStart(lengthBits(version), "0");
  bits += bytes.map((b) => b.toString(2).padStart(8, "0")).join("");
  bits += "0".repeat(Math.min(4, dataSize(version) * 8 - bits.length));
  bits = bits.padEnd(Math.ceil(bits.length / 8) * 8, "0");
  const data = (bits.match(/.{8}/g) ?? []).map((b) => parseInt(b, 2));
  for (let pad = 0xec; data.length < dataSize(version); pad ^= 0xec ^ 0x11) data.push(pad);

  // Blocks are written one codeword of each in turn; the last blocks may be one codeword longer.
  const count = BLOCKS[version - 1];
  const short = Math.floor(data.length / count);
  const shortBlocks = count - (data.length % count);
  let at = 0;
  const blocks = Array.from({ length: count }, (_, i) => data.slice(at, (at += short + (i < shortBlocks ? 0 : 1))));
  const checks = blocks.map((b) => ecc(b, ECC[version - 1]));
  const stream: number[] = [];
  for (let i = 0; i <= short; i++) for (const b of blocks) if (i < b.length) stream.push(b[i]);
  for (let i = 0; i < ECC[version - 1]; i++) for (const c of checks) stream.push(c[i]);

  const size = version * 4 + 17;
  const m = Array.from({ length: size }, () => Array<boolean>(size).fill(false));
  const fixed = Array.from({ length: size }, () => Array<boolean>(size).fill(false));
  const set = (x: number, y: number, dark: boolean) => {
    if (x < 0 || y < 0 || x >= size || y >= size) return;
    m[y][x] = dark;
    fixed[y][x] = true;
  };
  const square = (cx: number, cy: number, radius: number, light: number[]) => {
    for (let dy = -radius; dy <= radius; dy++) {
      for (let dx = -radius; dx <= radius; dx++) set(cx + dx, cy + dy, !light.includes(Math.max(Math.abs(dx), Math.abs(dy))));
    }
  };
  for (let i = 0; i < size; i++) {
    set(6, i, i % 2 === 0);
    set(i, 6, i % 2 === 0);
  }
  square(3, 3, 4, [2, 4]);
  square(size - 4, 3, 4, [2, 4]);
  square(3, size - 4, 4, [2, 4]);
  const marks = alignment(version);
  for (const y of marks) {
    for (const x of marks) {
      const corner = (x === 6 && (y === 6 || y === size - 7)) || (y === 6 && x === size - 7);
      if (!corner) square(x, y, 2, [1]);
    }
  }
  if (version >= 7) {
    let rest = version;
    for (let i = 0; i < 12; i++) rest = (rest << 1) ^ ((rest >>> 11) * 0x1f25);
    const info = (version << 12) | rest;
    for (let i = 0; i < 18; i++) {
      const a = size - 11 + (i % 3);
      const b = Math.floor(i / 3);
      set(a, b, bit(info, i));
      set(b, a, bit(info, i));
    }
  }
  const format = (which: number) => {
    let rest = which; // Level M is 00, so only the mask is written.
    for (let i = 0; i < 10; i++) rest = (rest << 1) ^ ((rest >>> 9) * 0x537);
    const info = ((which << 10) | rest) ^ 0x5412;
    for (let i = 0; i < 15; i++) {
      const dark = bit(info, i);
      set(8, i < 6 ? i : i < 8 ? i + 1 : size - 15 + i, dark);
      set(i < 8 ? size - 1 - i : i < 9 ? 7 : 14 - i, 8, dark);
    }
    set(8, size - 8, true);
  };
  format(0);

  // Two columns at a time from the right, up and down, around the fixed parts.
  let i = 0;
  for (let right = size - 1; right >= 1; right -= 2) {
    if (right === 6) right = 5;
    for (let step = 0; step < size; step++) {
      const y = ((right + 1) & 2) === 0 ? size - 1 - step : step;
      for (const x of [right, right - 1]) {
        if (fixed[y][x]) continue;
        m[y][x] = i < stream.length * 8 && bit(stream[i >>> 3], 7 - (i & 7));
        i++;
      }
    }
  }

  const masked = (which: number) => {
    format(which);
    return m.map((row, y) => row.map((dark, x) => (fixed[y][x] ? dark : dark !== MASKS[which](x, y))));
  };
  if (mask !== undefined) return masked(mask);
  return MASKS.map((_, which) => masked(which)).reduce((best, next) => (penalty(next) < penalty(best) ? next : best));
}

/** The dark modules as one path, with the four light modules around the code that scanners need. */
export function qrPath(text: string): { size: number; path: string } {
  const m = qrModules(text);
  const path = m
    .flatMap((row, y) =>
      [...row.map(Number).join("").matchAll(/1+/g)].map((run) => `M${run.index + 4} ${y + 4}h${run[0].length}v1h-${run[0].length}z`),
    )
    .join("");
  return { size: m.length + 8, path };
}
