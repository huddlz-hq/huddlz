# The neighborhoods of Outside

Nobody draws them. Each is a file of streets, buildings, parks and shores made
from OpenStreetMap, and a visitor loads only the one they are in.

To add one:

```sh
scripts/outside/fetch.sh LAT LON REACH raw.json
node scripts/outside/city.mjs raw.json LAT LON REACH priv/static/neighborhoods/NAME.json
```

`REACH` is how many meters it goes from the middle. Then add a line to `@places`
in `HuddlzWeb.OutsideLive`.

`coast.json` is the whole coast seen from above. It comes from
`coast-query.txt`, sent to an Overpass server, and `coast.mjs`.

Maps: © OpenStreetMap contributors, ODbL.
