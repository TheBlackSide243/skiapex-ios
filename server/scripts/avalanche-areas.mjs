// Writes the table of the areas with an avalanche bulletin, each with the box it is in, as
// src/snow.js has it in AREAS: `node scripts/avalanche-areas.mjs`, then paste what it prints.
// To run again when the warning services publish the outline of a new area.

const ROOT = 'https://regions.avalanches.org/';
const OUTLINES = ROOT + 'micro-regions/latest/';

const get = async url => {
  const res = await fetch(url, { headers: { 'User-Agent': 'SkiApex server' } });
  if (!res.ok) throw new Error(`${url}: ${res.status}`);
  return res;
};

const page = await (await get(ROOT)).text();
const areas = [...new Set([...page.matchAll(/micro-regions\/latest\/([^"/]+)_micro-regions\.geojson\.json/g)].map(m => m[1]))].sort();
if (!areas.length) throw new Error('no outlines listed at ' + ROOT);

const rows = [];
for (const area of areas) {
  const outline = await (await get(`${OUTLINES}${area}_micro-regions.geojson.json`)).json();
  let south = 90, west = 180, north = -90, east = -180;
  for (const feature of outline.features || []) {
    const geometry = feature.geometry || {};
    const polygons = geometry.type === 'Polygon' ? [geometry.coordinates] : geometry.type === 'MultiPolygon' ? geometry.coordinates : [];
    for (const polygon of polygons) {
      for (const [lon, lat] of polygon[0] || []) {
        south = Math.min(south, lat);
        north = Math.max(north, lat);
        west = Math.min(west, lon);
        east = Math.max(east, lon);
      }
    }
  }
  if (south > north) continue;
  const down = x => (Math.floor(x * 100) / 100).toFixed(2), up = x => (Math.ceil(x * 100) / 100).toFixed(2);
  rows.push(`  ['${area}', ${down(south)}, ${down(west)}, ${up(north)}, ${up(east)}],`);
}
console.log(`export const AREAS = [\n${rows.join('\n')}\n];`);
