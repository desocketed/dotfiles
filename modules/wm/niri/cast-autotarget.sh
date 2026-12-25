#!/usr/bin/env bash
# Points every new Dynamic Cast Target screencast at the focused monitor. niri holds such a cast back
# (no PipeWire stream, the portal's Start call waits) until a target is set; this sets it the moment
# the cast appears. Only casts still waiting for their stream count, so clearing a running cast's
# target by hand stays cleared; set-dynamic-cast-window/-monitor still switch it afterwards.
niri msg --json event-stream \
  | jq --unbuffered -r '.CastStartedOrChanged.cast
      | select(. != null and .is_dynamic_target and .pw_node_id == null and (.target | has("Nothing")))
      | .stream_id' \
  | while read -r stream; do
      echo "dynamic cast $stream has no target: casting the focused monitor"
      niri msg action set-dynamic-cast-monitor
    done
