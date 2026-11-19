#!/usr/bin/env python3
"""Per-UE NAS procedure latencies from an N2 (NGAP) capture taken on ran-vm.
usage: parse-ngap.py n2.pcapng > latency.csv
Columns: per-UE latencies (ms) and absolute epoch times of the first Registration Request and the
PDU Session Establishment Accept (for core-side burst completion time).
Registration: 5GMM Registration Request -> Registration Accept.
PDU session:  5GSM PDU Session Establishment Request -> Accept.
Requires NEA0 (null ciphering) so tshark can read NAS inside security-protected messages."""
import csv, json, subprocess, sys
from collections import defaultdict

MM = {0x41: "reg_req", 0x42: "reg_acc"}     # 5GMM Registration Request / Accept
SM = {0xC1: "pdu_req", 0xC2: "pdu_acc"}     # 5GSM PDU Session Establishment Req / Accept

def find(o, key):
    if isinstance(o, dict):
        for k, v in o.items():
            if k == key:
                yield from (v if isinstance(v, list) else [v])
            else:
                yield from find(v, key)
    elif isinstance(o, list):
        for i in o:
            yield from find(i, key)

raw = subprocess.run(
    ["tshark", "-r", sys.argv[1], "-Y", "ngap", "-T", "json", "--no-duplicate-keys",
     "-o", "nas-5gs.null_decipher:TRUE"],
    capture_output=True, text=True, check=True).stdout
ev = defaultdict(dict)
for pkt in json.loads(raw or "[]"):
    layers = pkt["_source"]["layers"]
    t = float(next(find(layers["frame"], "frame.time_epoch")))
    pdus = layers["ngap"] if isinstance(layers["ngap"], list) else [layers["ngap"]]
    for pdu in pdus:                         # SCTP may bundle several NGAP messages
        ids = list(find(pdu, "ngap.RAN_UE_NGAP_ID"))
        if not ids:
            continue
        ue = ids[0]
        for v in find(pdu, "nas_5gs.mm.message_type"):
            name = MM.get(int(v, 0))
            if name: ev[ue].setdefault(name, t)
        for v in find(pdu, "nas_5gs.sm.message_type"):
            name = SM.get(int(v, 0))
            if name: ev[ue].setdefault(name, t)

w = csv.writer(sys.stdout)
w.writerow(["ran_ue_ngap_id", "registration_ms", "pdu_session_ms", "reg_req_t", "pdu_acc_t"])
ok = okp = 0
for ue, e in sorted(ev.items(), key=lambda kv: int(kv[0])):
    reg = (e["reg_acc"] - e["reg_req"]) * 1000 if {"reg_req", "reg_acc"} <= e.keys() else ""
    pdu = (e["pdu_acc"] - e["pdu_req"]) * 1000 if {"pdu_req", "pdu_acc"} <= e.keys() else ""
    ok += reg != ""; okp += pdu != ""
    w.writerow([ue, f"{reg:.3f}" if reg != "" else "", f"{pdu:.3f}" if pdu != "" else "",
                f"{e['reg_req']:.6f}" if "reg_req" in e else "", f"{e['pdu_acc']:.6f}" if "pdu_acc" in e else ""])
print(f"{ok}/{len(ev)} UEs completed registration, {okp} PDU sessions", file=sys.stderr)
