# Catalog Identifier Lineage

Before moving product references into a new catalog, check whether each old ID or supplier alias still leads to a sellable item. This offline Perl CLI follows effective-dated routes, shows each rule it used, and stops with evidence when it encounters an overlap, cycle, or dead end. It never modifies or connects to a catalog.

## Quick start

Requires Perl 5.20+ with core modules only.

```sh
perl audit.pl examples/demo.json --strict
prove -v t
```

The synthetic demo resolves both the 2019 kettle SKU (through the 2023 SKU) and a legacy alias to the 2026 kettle. It also shows two concurrent vendor routes, a route cycle, a discontinued tray with no replacement, and a cup not yet introduced. The demo intentionally exits 1 in strict mode.

## Input

Use a UTF-8 JSON object with unique keys and these four fields:

| Field | Form | Meaning |
| --- | --- | --- |
| `as_of` | Gregorian date, `YYYY-MM-DD` | All statuses and routing use this date, never today's date. |
| `products` | List of objects with `id`, `introduced`, optional `retired` | Sellable from introduction, inclusive, until retirement, exclusive. Omit or set retirement to null to leave the interval open. |
| `routes` | List of objects with `id`, `from`, `to`, `start`, optional `end` | An effective-dated edge for an alias or retired product. Inclusive start, exclusive end; omit or set end to null for no cutoff. Rule IDs are unique. |
| `queries` | Nonempty list of unique IDs | Origins to resolve, such as references in a migration export. |

Identifiers are case-sensitive and consist of up to 48 ASCII letters, digits, periods, underscores, or hyphens, beginning with a letter. Input is limited to 2 MiB, 2,000 products, 1,000 routes, and 100 queries. To audit all aliases or historical IDs, supply them as queries (in batches if needed). The tool checks input structure globally but reports route findings only for paths reached by those queries on the chosen date.

## Reading the report

- `resolved` includes `sellable_id`. The path always includes the query ID, all visited destinations, and the endpoint. `route_ids` records the rules followed in that order.
- `overlapping_routes` lists concurrent rules on the reached ID, even if their targets agree. Touching date ranges are not concurrent. `sellable_with_route` detects a sellable SKU that also redirects; the tool does not silently pick one.
- `cycle` shows the exact loop including the repeated closing ID; the full path may start outside the loop.
- `retired_without_replacement`, `not_yet_introduced`, `alias_not_effective`, and `unknown_identifier` distinguish why no current endpoint can be proved. A not-yet-introduced product cannot act as a historical replacement origin.

Results are sorted by query ID; concurrent rule evidence is sorted by rule ID. Exit 0 means a report was produced (all queries resolved if strict); 1 means an unresolved query with `--strict`; 2 means invalid arguments, input, or a read failure (diagnostic on stderr, no report).

This is an audit tool; it does not infer product equivalence from names or recommend actual substitutes. MIT licensed.
