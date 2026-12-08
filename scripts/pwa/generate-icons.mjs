// Generates the PWA / home-screen icons from the brand logo.
//   node scripts/pwa/generate-icons.mjs [source-image]
// Default source is public/brand.webp (120 x 120). Re-run with a larger
// (>= 512 px, transparent background) logo for sharper install icons.
import { mkdir } from "node:fs/promises";
import path from "node:path";
import sharp from "sharp";

const root = path.resolve(import.meta.dirname, "../..");
const source = path.resolve(root, process.argv[2] ?? "public/brand.webp");
const white = { r: 255, g: 255, b: 255, alpha: 1 };

/** Logo centred on a white square; `fill` is the share of the side the logo takes. */
async function icon(size, fill, out) {
  const inner = Math.round(size * fill);
  const logo = await sharp(source)
    .resize(inner, inner, { fit: "contain", kernel: "lanczos3", background: { r: 0, g: 0, b: 0, alpha: 0 } })
    .toBuffer();
  await sharp({ create: { width: size, height: size, channels: 4, background: white } })
    .composite([{ input: logo, gravity: "center" }])
    .flatten({ background: white })
    .png({ compressionLevel: 9 })
    .toFile(path.join(root, out));
  console.log("wrote", out);
}

await mkdir(path.join(root, "public/icons"), { recursive: true });
await icon(192, 0.8, "public/icons/icon-192.png");
await icon(512, 0.8, "public/icons/icon-512.png");
// Maskable: Android crops to a circle/squircle, so keep the logo inside the 80% safe zone.
await icon(512, 0.6, "public/icons/maskable-512.png");
// iOS adds its own rounded corners and does not allow transparency.
await icon(180, 0.8, "src/app/apple-icon.png");
