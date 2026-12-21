# Municipality registry

`pt.json` holds the 308 Portuguese municipalities (CAOP boundaries from
`nmota/caop_GeoJSON`, simplified with mapshaper at 1.5% keep-shapes, projected
with d3-geo Mercator, one fit per region) as SVG paths in a 600x900 viewBox.
`gen-map.mjs <topojson> <out.json>` regenerates it (needs `d3-geo` and
`topojson-client`). Used by `Arcada.Municipalities`.
