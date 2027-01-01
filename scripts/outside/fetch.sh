#!/bin/sh
# One place from OpenStreetMap:  scripts/outside/fetch.sh LAT LON REACH out.json
python3 -I - "$1" "$2" "$3" > "$4.q" <<'P'
import sys, math
lat, lon, r = map(float, sys.argv[1:4]); r += 350
a, b = r / 110574, r / (111320 * math.cos(math.radians(lat)))
print(f"""[out:json][timeout:170][bbox:{lat-a:.5f},{lon-b:.5f},{lat+a:.5f},{lon+b:.5f}];
(
 way["building"]; relation["building"]["type"="multipolygon"];
 way["highway"~"^(motorway|trunk|primary|secondary|tertiary|residential|unclassified|living_street|pedestrian|motorway_link|trunk_link|cycleway|footway)$"]["footway"!~"sidewalk|crossing"];
 way["natural"~"^(water|coastline|beach|wetland)$"]; relation["natural"~"^(water|beach|wetland)$"];
 way["leisure"~"^(park|garden|pitch|playground|golf_course)$"]; relation["leisure"="park"];
 way["man_made"="pier"]; nwr["historic"~"^(fort|castle)$"]; nwr["man_made"="lighthouse"];
 node["place"~"^(city|town|suburb|neighbourhood|village|hamlet)$"];
 nwr["amenity"~"^(cafe|bar|restaurant|pub)$"]["name"];
);
out geom;""")
P
for try in 1 2 3 4 5 6; do
  curl -s -m 200 -A "paper-city-builder/1.0" --data-urlencode "data@$4.q" "https://overpass-api.de/api/interpreter" -o "$4"
  head -c 20 "$4" | grep -q '^{' && break
  sleep 15
done
rm -f "$4.q"
ls -la "$4"
