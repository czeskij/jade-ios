"""Run with pyshp, pyproj and shapely. Sources (City of Gdańsk, CC BY):
https://ckan.multimediagdansk.pl/dataset/granice-dzielnic-w-gdansku
https://ckan.multimediagdansk.pl/dataset/c24aa637-3619-4dc2-a171-a23eec8f2172
Usage: python districts.py dzielnice.zip stopsingdansk.json > Jade/Districts.json
"""
import json
import sys
import shapefile
from shapely.geometry import shape, Point
from pyproj import Transformer

transform = Transformer.from_crs(4326, 2177, always_xy=True)
areas = [(row.record["NAZWA"], shape(row.shape.__geo_interface__))
         for row in shapefile.Reader(sys.argv[1]).iterShapeRecords()]
result = {}
for stop in json.load(open(sys.argv[2]))["stops"]:
    point = Point(*transform.transform(stop["stopLon"], stop["stopLat"]))
    for name, area in areas:
        if area.covers(point):
            result[stop["stopId"]] = name
            break
print(json.dumps(result, ensure_ascii=False, sort_keys=True, indent=2))
