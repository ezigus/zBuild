# design notes (#2660)
Final answer: scratch/design/design-reply.txt (a delta on the plan under Records). Written and complete.
It fixes DSCHCK-18 (full SPEC ids in DSSTEP-14), DSCOVR-10 / DSCHCK-19 / DSCHCK-20 (no map exemption).
Design point: map members are separate processes; runner's exit trap (runner-main-traps.sh) and cycle signal
handler both call plugin_stop_running, so it sweeps every stage scratch's .zb-read-mask.log
(empty after reporting). No map.sh step. New SPECs DSKLWH, DSSGWH, DSMPSG, DSMPWH.
Left: nothing.
