#!/usr/bin/env python3
"""Prints a CreateMonitorRequest from clinic-monitor.json. Usage: monitor_plan.py future | past MINUTES"""
import datetime, json, sys

cfg = json.load(open("infra/amp/clinic-monitor.json"))
evaluators = cfg["evaluators"]
body = {"displayName": cfg["displayName"], "description": cfg["description"], "environmentName": "default",
        "samplingRate": cfg["samplingRate"], "evaluators": evaluators}
if sys.argv[1] == "future":
    body |= {"name": "clinic-session-checks", "type": "future", "intervalMinutes": 5}
else:
    now = datetime.datetime.now(datetime.timezone.utc).replace(microsecond=0)
    start = now - datetime.timedelta(minutes=int(sys.argv[2]))
    body |= {"name": "clinic-last-session", "type": "past", "displayName": "Last demo session",
             "traceStart": start.isoformat().replace("+00:00", "Z"), "traceEnd": now.isoformat().replace("+00:00", "Z")}
print(json.dumps(body))
