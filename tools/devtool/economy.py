"""
A sector's economy, from the bridge's economy command (SectorEconomy): what each haven charges and
pays, every trade route with an estimated travel time and WP an hour for a ship, what each hull
earns trading and how long it takes to pay for itself, what is wrong with the market, and what
the 0.x economy has yet to estimate (SCOPE). The economy screen (World: Economy; Parts: e) and the
economy task show it.

    python3 tools/devtool/economy.py [sector=sector_elace] [ship=courier]

Times are estimates from the ship's numbers, not flown: top speed = thrust / (mass * drag) with the
hold's cargo counted in the mass, plus the lag of speeding up and slowing down and the stops.
"""

import math
import os
import sys

APPROACH_TIME = 30.0  # s at each stop slowing for the dock and lining up, besides the dock itself (a guess, not flown)
MINING_REF_KM = 15.0  # km field-to-buyer haul when no positive-margin route exists
MINING_SEC_PER_UNIT = 18.0  # s per unit of ore extracted (cracking, lasering, scooping)
SALVAGE_IDS = (
    "commodity_scrap",
    "commodity_salvaged_parts",
    "commodity_intact_components",
    "commodity_biotech",
    "commodity_relic",
)
DEFAULT_SECTOR = "sector_elace"
DEFAULT_SHIP = "courier"

# What the 0.x economy covers (one sector to trade in, no jumps): (what, how this view stands on it,
# status). "shown" and "estimated" are here; "to estimate" is in the game but not worked out here
# yet; "after 0.x" is not in the game.
SCOPE = [
    ("Market", "What each haven charges and pays for every commodity, at even markups and standing 0", "shown"),
    ("Markups", "Each station rolls 0..{markup:.0%} on its prices every 24-36 min of world time: shown as a route's margin range", "shown"),
    ("Standing", "Moves prices up to {standing:.0%} either way; buying and selling back at one haven is checked at the best standing", "checked"),
    ("Trade routes", "Every seller to every other haven of the sector that buys, and which NPC factions may fly it", "shown"),
    ("Problems", "Stock that pays nowhere in the sector, and havens that pay as much as they charge: content problems in 0.x", "checked"),
    ("Travel times", "Each leg from the ship's top speed (thrust, fitted mass, cargo, drag) plus speeding up, slowing down and docking", "estimated"),
    ("WP an hour", "A full hold one way and back empty, at even markups; the best route per hull, and the hours it takes to earn the hull", "estimated"),
    ("Mining", "Ore from the fields to the best ore buyer at an estimated yield per unit, plus flight and dock", "estimated"),
    ("Salvage", "Best buyer price per unit for scrap, salvaged parts, intact components, xeno-biotech and relic alloys", "estimated"),
    ("Bounties and wages", "Patrol pay per hour (of ship value) and war/posted bounties per equal-value kill", "estimated"),
    ("Running costs", "Hull repair share, bounties needed to cover a half-hull repair, and trade-in hull loss", "estimated"),
    ("Between sectors", "Routes across jumps and their fuel; stock that pays only in another sector becomes a warning (SectorEconomy.STOCK_MUST_PAY_IN_SECTOR)", "after 0.x"),
]
STATUS_COLOURS = {"shown": "green", "checked": "green", "estimated": "cyan", "to estimate": "yellow", "after 0.x": "dim"}


def scope_lines(economy):
    """SCOPE with the economy's own numbers filled in: [(what, about, status)]."""
    return [(what, about.format(markup=economy.get("markup_max", 0.5), standing=economy.get("standing_share", 0.1)), status)
            for what, about, status in SCOPE]


def ship(economy, ship_id):
    """The ship `ship_id` from the economy's ships, or the default one (DEFAULT_SHIP, else the first)."""
    ships = economy.get("ships", [])
    by_id = {entry["id"]: entry for entry in ships}
    return by_id.get(ship_id) or by_id.get(DEFAULT_SHIP) or (ships[0] if ships else None)


def top_speed(entry, drag, cargo_kg=0.0):
    """m/s the ship holds at full thrust with `cargo_kg` in the hold."""
    mass = entry["mass"] + cargo_kg
    return entry["thrust"] / (mass * drag) if mass > 0 and drag > 0 else 0.0


def leg_seconds(km, speed, drag):
    """Seconds to fly `km` at `speed` top speed: with linear drag a ship gets to most of its top
    speed in about 1/drag s, so it trails a flying start by that, and as much again slowing down."""
    if speed <= 0:
        return math.inf
    return km * 1000.0 / speed + 2.0 / drag


def trip(route, entry, economy):
    """A full hold of the route's commodity one way, back empty: {units, cargo_kg, load (WP to buy
    it), profit (WP a trip), loaded, empty, stops, total (s), wp_hour}."""
    drag, units = economy["drag"], int(entry["hold"])
    cargo = units * route["mass"]
    loaded = leg_seconds(route["km"], top_speed(entry, drag, cargo), drag)
    empty = leg_seconds(route["km"], top_speed(entry, drag), drag)
    stops = 2.0 * (economy["dock_time"] + APPROACH_TIME)
    total = loaded + empty + stops
    profit = units * (route["sale"] - route["buy"])
    return {"units": units, "cargo_kg": cargo, "load": units * route["buy"], "profit": profit, "loaded": loaded, "empty": empty,
            "stops": stops, "total": total, "wp_hour": profit * 3600.0 / total if math.isfinite(total) and total > 0 else 0.0}


def ranked_routes(economy, entry):
    """[(route, trip)] for the ship, most WP an hour first."""
    rows = [(route, trip(route, entry, economy)) for route in economy.get("routes", [])]
    return sorted(rows, key=lambda item: -item[1]["wp_hour"])


def ship_rows(economy):
    """Every hull's trading here: [{ship, speed, loaded_speed (with its hold full of the best
    route's cargo), route, trip, hours (to earn its own value; inf: no route pays)}], best earner first."""
    out = []
    for entry in economy.get("ships", []):
        ranked = ranked_routes(economy, entry)
        route, best = ranked[0] if ranked and ranked[0][1]["wp_hour"] > 0 else (None, None)
        speed = top_speed(entry, economy["drag"])
        loaded = top_speed(entry, economy["drag"], best["cargo_kg"]) if best else speed
        hours = entry["value"] / best["wp_hour"] if best else math.inf
        out.append({"ship": entry, "speed": speed, "loaded_speed": loaded, "route": route, "trip": best, "hours": hours})
    return sorted(out, key=lambda row: -(row["trip"]["wp_hour"] if row["trip"] else 0.0))


def market_grid(economy):
    """(commodity ids, rows): one row per haven with each commodity's cell (charge, pays), None where neither."""
    goods = [item["id"] for item in economy.get("commodities", []) if item["sold_at"] or item["bought_at"]]
    rows = []
    for haven in economy.get("havens", []):
        rows.append((haven, [(haven["sells"].get(good), haven["buys"].get(good)) for good in goods]))
    return goods, rows


def names(economy):
    """{commodity or haven id: its name}."""
    out = {item["id"]: item["name"] for item in economy.get("commodities", [])}
    out.update({haven["id"]: haven["name"] for haven in economy.get("havens", [])})
    return out


def best_buyer(economy, commodity_id):
    """(haven_name, price) for the highest-paying haven in `economy`, or (None, 0)."""
    best_name, best_price = None, 0
    for haven in economy.get("havens", []):
        price = int(haven.get("buys", {}).get(commodity_id, 0) or 0)
        if price > best_price:
            best_name, best_price = haven.get("name", haven.get("id", "")), price
    return best_name, best_price


def mining_estimate(entry, economy):
    """Estimated ore-mining trip and WP/h for `entry` to the best ore buyer."""
    buyer, price = best_buyer(economy, "commodity_ore")
    ore_mass = next((float(item.get("mass", 50.0)) for item in economy.get("commodities", []) if item.get("id") == "commodity_ore"), 50.0)
    pos_kms = sorted(float(r["km"]) for r in economy.get("routes", []) if r.get("sale", 0) > r.get("buy", 0) and r.get("km", 0) > 0)
    haul_km = max(10.0, min(30.0, pos_kms[len(pos_kms) // 2])) if pos_kms else MINING_REF_KM
    drag, units = economy["drag"], int(entry["hold"])
    cargo_kg = units * ore_mass
    loaded = leg_seconds(haul_km, top_speed(entry, drag, cargo_kg), drag)
    empty = leg_seconds(haul_km, top_speed(entry, drag), drag)
    stops = economy["dock_time"] + APPROACH_TIME
    extract = units * MINING_SEC_PER_UNIT
    trip_s = extract + loaded + empty + stops
    trip_wp = units * price
    wp_hour = trip_wp * 3600.0 / trip_s if units > 0 and price > 0 and math.isfinite(trip_s) and trip_s > 0 else 0.0
    val = float(entry.get("value", 0.0))
    return {
        "commodity": "commodity_ore", "buyer": buyer, "unit_price": price, "units": units, "haul_km": haul_km,
        "trip_s": trip_s, "trip_wp": trip_wp, "wp_hour": wp_hour,
        "roi_hour": wp_hour / val if val > 0 else 0.0,
        "payback_h": val / wp_hour if wp_hour > 0 else math.inf,
    }


def bounty_and_wage_estimate(entry, economy):
    """Patrol wages and equal-value war/posted bounty rates for `entry`."""
    patrol_share = float(economy.get("patrol_wage_share", 0.6))
    war_share = float(economy.get("bounty_war_share", 0.2))
    post_share = float(economy.get("bounty_post_share", 0.1))
    escort_share = float(economy.get("escort_share", 0.2))
    val = float(entry.get("value", 0.0))
    patrol_wp_hour = val * patrol_share
    return {
        "patrol_wp_hour": patrol_wp_hour,
        "patrol_roi_hour": patrol_share,
        "patrol_payback_h": 1.0 / patrol_share if patrol_share > 0 else math.inf,
        "war_bounty": val * war_share,
        "post_bounty": val * post_share,
        "kills_for_1h": 1.0 / war_share if war_share > 0 else math.inf,
        "kills_for_patrol": patrol_share / war_share if war_share > 0 else math.inf,
        "escort_share": escort_share,
    }


def salvage_estimate(economy):
    """Best buyer prices for each salvageable commodity present in `economy`."""
    label = names(economy)
    out = []
    for cid in SALVAGE_IDS:
        buyer, price = best_buyer(economy, cid)
        if price > 0:
            out.append({"id": cid, "name": label.get(cid, cid), "buyer": buyer, "unit_price": price})
    return out


def running_costs_estimate(entry, economy):
    """Hull repair and trade-in depreciation costs for `entry`."""
    repair_share = float(economy.get("repair_cost_share", 0.5))
    part_sell_share = float(economy.get("part_sell_share", 0.5))
    war_share = float(economy.get("bounty_war_share", 0.2))
    val = float(entry.get("value", 0.0))
    full_repair_wp = val * repair_share
    half_repair_wp = full_repair_wp * 0.5
    return {
        "full_repair_wp": full_repair_wp,
        "half_repair_wp": half_repair_wp,
        "half_repair_bounties": (0.5 * repair_share) / war_share if war_share > 0 else math.inf,
        "trade_in_loss_wp": val * (1.0 - part_sell_share),
    }


def duration(seconds):
    if not math.isfinite(seconds):
        return "never"
    if seconds >= 3600:
        return "%.1f h" % (seconds / 3600.0)
    return "%d:%02d" % (seconds // 60, seconds % 60)


def report(economy, ship_id=""):
    """The economy as plain text lines (the task's output)."""
    entry = ship(economy, ship_id)
    label = names(economy)
    lines = ["ECONOMY %s%s" % (economy["sector"], " (the evolution arena: problems are only warnings)" if economy.get("practice") else "")]
    goods, grid = market_grid(economy)
    lines.append("Market (WP a unit: sells / pays; even markups, standing 0):")
    lines.append("  %-20s " % "" + " ".join("%-13s" % label.get(good, good)[:13] for good in goods))
    for haven, cells in grid:
        lines.append("  %-20s " % haven["name"][:20] + " ".join("%-13s" % (
            "%s / %s" % (sold if sold is not None else "-", paid if paid is not None else "-") if sold is not None or paid is not None else "")
            for sold, paid in cells))
    problems = economy.get("problems", [])
    lines.append("Problems (%d):" % len(problems))
    for problem in problems:
        lines.append("  %s %s" % ("ERROR" if problem["hard"] else "warn ", problem["text"]))
    if entry is not None:
        lines.append("Routes for %s (hold %d units, %.0f m/s empty):" % (entry["id"], entry["hold"], top_speed(entry, economy["drag"])))
        for route, done in ranked_routes(economy, entry):
            lines.append("  %-16s %-18s -> %-18s %+4d a unit, %5.1f km, trip %7s, %+7.0f WP/h  %s" % (
                route["name"][:16], route["from_name"][:18], route["to_name"][:18], route["sale"] - route["buy"], route["km"],
                duration(done["total"]), done["wp_hour"], ", ".join(route["factions"]) or "no NPC"))
    lines.append("Hulls trading here (best route each):")
    for row in ship_rows(economy):
        route = row["route"]
        lines.append("  %-22s %4.0f m/s, hold %3d, %+7.0f WP/h, earns its %d WP in %s%s" % (
            row["ship"]["id"], row["speed"], row["ship"]["hold"], row["trip"]["wp_hour"] if row["trip"] else 0.0, row["ship"]["value"],
            duration(row["hours"] * 3600.0), " (%s, %s -> %s)" % (route["name"], route["from_name"], route["to_name"]) if route else ""))
    if entry is not None:
        val = float(entry.get("value", 0.0))
        ranked = ranked_routes(economy, entry)
        best_route, best_trip = ranked[0] if ranked and ranked[0][1]["wp_hour"] > 0 else (None, None)
        trade_wph = best_trip["wp_hour"] if best_trip else 0.0
        trade_roi = trade_wph / val if val > 0 else 0.0
        trade_payback = val / trade_wph if trade_wph > 0 else math.inf
        mine = mining_estimate(entry, economy)
        bw = bounty_and_wage_estimate(entry, economy)
        salv = salvage_estimate(economy)
        costs = running_costs_estimate(entry, economy)
        lines.append("Role estimates for %s (value %d WP, hold %d):" % (entry["id"], entry["value"], entry["hold"]))
        lines.append("  Trading (best)    %+7.0f WP/h  (%.2fx val/h, payback %s%s)" % (
            trade_wph, trade_roi, duration(trade_payback * 3600.0),
            ", %s" % best_route["name"] if best_route else ""))
        lines.append("  Mining (Ore)      %+7.0f WP/h  (%.2fx val/h, payback %s, %d WP/u at %s, %.1f km)" % (
            mine["wp_hour"], mine["roi_hour"], duration(mine["payback_h"] * 3600.0),
            mine["unit_price"], mine["buyer"] or "none", mine["haul_km"]))
        lines.append("  Patrol wages      %+7.0f WP/h  (%.2fx val/h, payback %s, escort %.0f%%)" % (
            bw["patrol_wp_hour"], bw["patrol_roi_hour"], duration(bw["patrol_payback_h"] * 3600.0),
            bw["escort_share"] * 100.0))
        lines.append("  Bounties (equal)   %6.0f WP/kill war (+%.0f posted); %.1f kills/h = patrol, %.1f = 1h payback" % (
            bw["war_bounty"], bw["post_bounty"], bw["kills_for_patrol"], bw["kills_for_1h"]))
        if salv:
            lines.append("  Salvage buyers     %s" % ", ".join("%s %d WP (%s)" % (s["name"], s["unit_price"], s["buyer"]) for s in salv))
        lines.append("  Running costs      full repair %.0f WP, 50%% hull %.0f WP (%.1f war kills), trade-in loss %.0f WP" % (
            costs["full_repair_wp"], costs["half_repair_wp"], costs["half_repair_bounties"], costs["trade_in_loss_wp"]))
    lines.append("Scope (0.x):")
    for what, about, status in scope_lines(economy):
        lines.append("  %-18s %-12s %s" % (what, status, about))
    return lines


def main(argv):
    values = dict(arg.split("=", 1) for arg in argv if "=" in arg)
    sys.path.insert(0, os.path.dirname(os.path.dirname(os.path.abspath(__file__))))
    from devtool.bridge import Bridge, BridgeError
    bridge = Bridge()
    try:
        economy = bridge.call("economy", sector=values.get("sector", DEFAULT_SECTOR))
    except BridgeError as error:
        print(error)
        return 1
    finally:
        bridge.close()
    print("\n".join(report(economy, values.get("ship", ""))))
    return 1 if any(problem["hard"] for problem in economy["problems"]) else 0


if __name__ == "__main__":
    sys.exit(main(sys.argv[1:]))
