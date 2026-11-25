# Upgrading a county

Every California county is already configured. `CaliforniaCounties.all` holds
all 58, and `CountySources.statewide` builds each one against the shared
statewide parcel layer, which gives it parcels, a boundary, a mailable street
address, and address search out of the box.

This document is about the other case: a county that publishes its own services
with more than the statewide fabric carries — a land-use class, an acreage, real
address points, an aerial history, an owner name — and that is therefore worth
reading directly. Riverside and San Bernardino are the two done so far.

The work is the same either way: describe the county's services in one
`CountySource`, write the adapters that read that county's schema, and replace
its statewide entry. No code outside `CountySource` and its adapters should
branch on a county identifier. If you find yourself writing
`if (source.id == ...)`, the fact belongs on `CountySource` instead.

`lib/data/services/county_source.dart` is the single registry.

## 0. Check what the county actually adds

The statewide layer already publishes, for every county, a parcel polygon, an
assessor parcel number, and a situs address split into house number, direction,
street name, street type, unit, city, and ZIP. A county service is worth wiring
up when it adds facts on top of that — not when it merely repeats them in a
different schema.

## 1. GIS layers

Add a `CountySource` entry with the county's address and parcel query
endpoints, the `outFields` each layer needs, and its five-digit `fips`. Reuse
the `id`, `displayName`, `initialCenter`, and `extent` already in
`CaliforniaCounties`; the id in particular scopes offline snapshots and
owner-cache rows, so it must never change once shipped.

Boundaries need no work: every county reads its polygon from the California
State Geoportal's `CA_Counties` layer under `boundaryFilter: "FIPS='<nnn>'"`,
which is the three-digit form, while `countyFilter` uses the five-digit form the
statewide parcel layer keys on.

Write an `ArcGisFeatureMapper` for the county. Counties publish the same facts
under different field names, so the mapper is where `PRCLNUM` becomes `apn`.
Leave a field empty rather than guessing when a county publishes no equivalent,
and say so in the mapper's doc comment.

Replace the county's entry in `CountySources.all`, which selects on the county
id and otherwise falls through to `statewide(county)`.

### Filters, and where they apply

`countyFilter` restricts a shared statewide layer to one county. It is applied
where a result crossing the county line would be wrong — address search and
offline downloads — and deliberately **not** to viewport drawing. The visible
rectangle already bounds a viewport query, and a map panned over a county line
should keep rendering rather than go half blank. A county with its own services
leaves it at the `1=1` default.

### Address points from a parcel layer

A county with no address-point service can answer address queries from its
parcel layer, as the 56 statewide counties do: point `addressQuery` at the same
endpoint, set `addressQueryParameters` to ask for the polygon centroid instead
of the rings, and supply an `addressMapper` that reads the centroid. When
`addressQuery == parcelQuery`, `ArcGisService.sharesAddressLayer` is true and an
offline download fetches each row once and stores it as both.

## 2. Aerial imagery

Supply an `ImageryCatalogFactory`. If the county's `ImageServer` catalog has
the same shape as Riverside's, reuse `ImageryCatalogService`; otherwise write a
catalog service for it. Leave `imageryCatalog` unset when the county has no
aerial history in this build — the workspace hides the imagery control rather
than offering an empty year list.

## 3. Owner names

Inspect the public GIS layer schema and a sample of parcel records. When the
publisher exposes a usable owner-name field, map it in a `ParcelFieldMap`
and supply an `ArcGisParcelOwnerSource` for that layer. The St. Louis city and
county configurations in `county_source.dart` show examples. Leave
`ownerSource` unset for a layer with missing or redacted owner attributes.
Property selection can still show its address, parcel identifier and other facts.

### The situs fallback comes free

Do not write an APN-to-address resolver. `SitusAddressRepository`, implemented
by `StatewideSitusService`, already fills in the street address of any parcel
whose county publishes none, for every county. It looks the address up
**spatially**, from a point inside the parcel, because assessor numbers are
formatted per county — San Bernardino's own layer writes `0128-061-48` where the
statewide fabric writes `012806148` — and a string match would fail exactly where
the fallback is most needed.

### `null` versus throwing

The two are not interchangeable and the map renders them differently.

- Return `null` when the source answered and had no unambiguous match. The
  result is cached, so the property is not rechecked on every selection.
- Throw when the source could not be reached, parsed, or refused the request.
  The repository then falls back to any previously saved answer rather than
  blanking an owner the map already showed.

### Caching

Address and parcel selections share a cache key when their parcel IDs match.
A lookup reads cached results only for the current layer URL, including when
the layer is offline. The property card labels cached names as saved locally.

## 4. Legal and licensing

Record what the county actually permits in the README. Owner names are public
record in some counties and redacted in others.

Check whether an advertised owner field actually contains names. For example,
San Bernardino publishes a protection notice in its owner column. Atlas treats
that value as unpublished.

Note redistribution terms before shipping snapshots.

## 5. Performance

Two rules, both measured against the statewide layer and both easy to violate
by accident:

- **Never ask a spatially filtered query for a few rows.** The same envelope
  query took 12 seconds at `resultRecordCount=100` and 0.4 seconds at 200; a
  point lookup took 42 seconds at 1 and 0.3 seconds at 250, returning the
  identical feature. `ArcGisService.fastPathRecordCount` is the floor, and
  spatial queries below it request the floor and discard the surplus. Keep any
  new spatial query above it.
- **Do not wrap a search column in `UPPER()` unless the data needs it.** It
  stops the server using the column's index. `uppercaseAddressSearch` exists so
  that a county whose address text is already upper-case does not pay for it.

## 6. Verify

```shell
flutter analyze
flutter test
```

Add a `CountySource` test asserting the county's field lists match what its
mapper reads, and a resolver test driving `MockClient` with a captured payload
from the county's real response.

Replacing the county in `CountySources.all` is all the county picker needs; the
workspace picks the list up from `AppDependencies.counties`. Run the app and
switch to the county to confirm its boundary, imagery years, and framing are
the ones you configured.
