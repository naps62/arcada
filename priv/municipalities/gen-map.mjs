// Build simplified SVG paths for the 308 municipalities (mainland + insets).
import fs from "node:fs";
import { geoMercator, geoPath } from "d3-geo";
import { feature } from "topojson-client";

const [, , topoPath, outPath] = process.argv;
const topo = JSON.parse(fs.readFileSync(topoPath, "utf8"));
const fc = feature(topo, Object.values(topo.objects)[0]);

const small = new Set(["de", "da", "do", "das", "dos", "e", "a"]);
const title = (s) =>
  s
    .toLowerCase()
    .split(/(\s+|-)/)
    .map((w, i) => (i > 0 && small.has(w) ? w : w.charAt(0).toUpperCase() + w.slice(1)))
    .join("");
const slug = (s) =>
  s.normalize("NFD").replace(/[\u0300-\u036f]/g, "").toLowerCase().replace(/[^a-z0-9]+/g, "-").replace(/^-|-$/g, "");

const region = (f) => {
  const d = f.properties.distrito || "";
  if (/AÇORES/i.test(d)) return "acores";
  if (/Madeira|Porto Santo/i.test(d)) return "madeira";
  return "continente";
};

const groups = { continente: [], acores: [], madeira: [] };
fc.features.forEach((f) => groups[region(f)].push(f));

// Frame boxes inside a 600 x 900 viewBox.
const boxes = {
  continente: [[196, 8], [592, 892]],
  acores: [[8, 596], [188, 694]],
  madeira: [[52, 752], [160, 852]],
};

const out = [];
for (const [r, feats] of Object.entries(groups)) {
  const proj = geoMercator().fitExtent(boxes[r], { type: "FeatureCollection", features: feats });
  const path = geoPath(proj).digits(1);
  for (const f of feats) {
    const name = title(f.properties.name);
    const [cx, cy] = path.centroid(f);
    out.push({
      dico: f.properties.dico,
      name,
      slug: slug(name),
      distrito: r === "continente" ? title(f.properties.distrito) : r === "acores" ? "Açores" : "Madeira",
      region: r,
      cx: Math.round(cx * 10) / 10,
      cy: Math.round(cy * 10) / 10,
      d: path(f),
    });
  }
}
// Two municipalities can share a name (Lagoa in Faro and in Açores): disambiguate by region.
const seen = new Map();
out.forEach((o) => seen.set(o.slug, (seen.get(o.slug) || 0) + 1));
out.forEach((o) => { if (seen.get(o.slug) > 1 && o.region !== "continente") o.slug += "-" + o.region; });
out.sort((a, b) => a.name.localeCompare(b.name, "pt"));
fs.writeFileSync(outPath, JSON.stringify(out));
console.log(out.length, "features", fs.statSync(outPath).size, "bytes");
console.log(out.find((m) => m.slug === "braga"));
