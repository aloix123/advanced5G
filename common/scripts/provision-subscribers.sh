#!/usr/bin/env bash
# usage: K=<hex> OPC=<hex> [MONGO_URI=...] provision-subscribers.sh <count>
# Adds IMSIs 999700000000001 .. 99970000000000N (DNN internet, SST 1).
# Document schema is identical to `open5gs-dbctl add <imsi> <k> <opc>` (open5gs main, misc/db),
# but all N subscribers are written in one bulk upsert (idempotent, much faster than N mongosh calls).
# Keys are taken from the environment only; never write them to a file.
set -euo pipefail
N=${1:-1000}
: "${K:?set K}" "${OPC:?set OPC}"
MONGO_URI=${MONGO_URI:-mongodb://localhost/open5gs}
mongosh --quiet "$MONGO_URI" --eval "
const K='$K', OPC='$OPC', N=$N;
const bw = (v) => ({value: NumberInt(1000000000), unit: NumberInt(0)});
const ops = [];
for (let i = 1; i <= N; i++) {
  const imsi = '99970' + String(i).padStart(10, '0');
  ops.push({replaceOne: {filter: {imsi: imsi}, upsert: true, replacement: {
    schema_version: NumberInt(1), imsi: imsi,
    msisdn: [], imeisv: [], mme_host: [], mm_realm: [], purge_flag: [],
    slice: [{sst: NumberInt(1), default_indicator: true, session: [{
      name: 'internet', type: NumberInt(3),
      qos: {index: NumberInt(9), arp: {priority_level: NumberInt(8),
            pre_emption_capability: NumberInt(1), pre_emption_vulnerability: NumberInt(2)}},
      ambr: {downlink: bw(), uplink: bw()},
      pcc_rule: [], _id: new ObjectId()}], _id: new ObjectId()}],
    security: {k: K, op: null, opc: OPC, amf: '8000'},
    ambr: {downlink: bw(), uplink: bw()},
    access_restriction_data: 32, network_access_mode: 0, subscriber_status: 0,
    operator_determined_barring: 0, subscribed_rau_tau_timer: 12, __v: 0}}});
}
db.subscribers.bulkWrite(ops);
print('subscribers in db: ' + db.subscribers.countDocuments({}));
"
