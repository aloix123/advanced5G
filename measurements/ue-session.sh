#!/usr/bin/env bash
# Runs on ran-vm. Main gNB + N UEs (IMSI ...001 upward), each with a PDU session
# (uesimtun0 is the first UE). Used for E2 load states, E4, E6 and E7 "existing session".
# usage: ue-session.sh up [N]   -> prints the IP of uesimtun0
#        ue-session.sh down
U=/opt/UERANSIM/build; C=/opt/UERANSIM/config
down() { sudo pkill -f "testbed-ue.yaml"; pkill -f "testbed-gnb.yaml"; sleep 0.5; } 2>/dev/null
case ${1:-up} in
  down) down ;;
  up)
    N=${2:-1}
    down
    nohup $U/nr-gnb -c $C/testbed-gnb.yaml > /tmp/gnb.log 2>&1 &
    for _ in $(seq 100); do grep -q "NG Setup procedure is successful" /tmp/gnb.log && break; sleep 0.05; done
    sudo nohup $U/nr-ue -c $C/testbed-ue.yaml -n "$N" > /tmp/ue.log 2>&1 &
    for _ in $(seq $((200 + N * 2))); do
      [ "$(grep -c "TUN interface" /tmp/ue.log)" -ge "$N" ] && break; sleep 0.05
    done
    ok=$(grep -c "TUN interface" /tmp/ue.log)
    [ "$ok" -ge "$N" ] || { echo "only $ok/$N UE sessions up" >&2; tail -3 /tmp/ue.log >&2; exit 1; }
    for _ in $(seq 50); do ip -4 -o addr show uesimtun0 >/dev/null 2>&1 && break; sleep 0.1; done
    ip -4 -o addr show uesimtun0 | awk '{print $4}' | cut -d/ -f1 ;;
esac
