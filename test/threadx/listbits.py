import json,sys
d=json.load(sys.stdin)
rows=d.get("latest") or []
print("%-5s %-7s %-6s %-6s %-34s %s" % ("cores","core","hz","isa","featinfo","name"))
for r in rows:
    isa="rv64" if (r.get("isainfo") or "").startswith("rv64") else "rv32"
    print("%-5s %-7s %-6s %-6s %-34s %s" % (r.get("corecnt"), r.get("core"), r.get("corehz"), isa, (r.get("featinfo") or "")[:34], r.get("name")))
