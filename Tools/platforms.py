"""Generate offline OSM platforms (ODbL), with osmium and shapely.
python platforms.py Gdansk.osm.pbf stopsingdansk.json > Jade/Platforms.json
https://download.bbbike.org/osm/bbbike/Gdansk/
https://www.openstreetmap.org/copyright
ZTM stop catalogue CC BY, City of Gdańsk (used for validation).
"""
import collections
import json
import sys
import osmium
from shapely.geometry import LineString, Point

def xy(lat, lon):
    return lon * 64800, lat * 111300

stops = {str(s['stopId']): s for s in json.load(open(sys.argv[2]))['stops']
         if s['zoneName'] == 'Gdańsk' and not (s['virtual'] or s['depot'] or s['nonpassenger'])}
ways = []
positions = {}
for obj in osmium.FileProcessor(sys.argv[1]).with_locations().with_filter(
        osmium.filter.KeyFilter('public_transport', 'railway')):
    tags = dict(obj.tags)
    ref = tags.get('ref:ztm')
    if obj.is_node() and tags.get('public_transport') == 'stop_position' and ref in stops:
        positions[ref] = Point(xy(obj.location.lat, obj.location.lon))
    if obj.is_way() and (tags.get('railway') == 'platform' or tags.get('public_transport') == 'platform'):
        points = [[n.lat, n.lon] for n in obj.nodes if n.location.valid()]
        if len(points) == len(obj.nodes) and len(points) >= 2 and tags.get('train') != 'yes':
            ways.append((obj.id, tags, points, LineString([xy(*p) for p in points])))

matches = {}
for ref, stop in stops.items():
    point = Point(xy(stop['stopLat'], stop['stopLon']))
    anchor = positions.get(ref)
    options = []
    for osm, tags, path, line in ways:
        if abs(path[0][0] - stop['stopLat']) > .002 or abs(path[0][1] - stop['stopLon']) > .003:
            continue
        name = tags.get('name', '')
        full = stop['stopName'] + ' ' + stop['stopCode']
        if name and name not in (stop['stopName'], full):
            continue
        tram = tags.get('tram') == 'yes' or tags.get('railway') == 'platform'
        if stop['type'] != 'BUS_TRAM' and (stop['type'] == 'TRAM') != tram:
            continue
        if tags.get('ref:ztm', ref) != ref or line.distance(point) > 30:
            continue
        if name == full or tags.get('ref:ztm') == ref:
            score = -50 + line.distance(point)
        elif anchor is not None and anchor.distance(point) < 40 and line.distance(anchor) < 9:
            score = line.distance(anchor)
        else:
            continue
        options.append((score, osm, path))
    options.sort()
    if options and (len(options) == 1 or options[1][0] - options[0][0] >= 1.5):
        _, osm, path = options[0]
        matches[ref] = dict(way=osm, points=path)
usage = collections.Counter(entry['way'] for entry in matches.values())
print(json.dumps({key: value for key, value in matches.items() if usage[value['way']] == 1},
                 sort_keys=True, separators=(',', ':')))
