#!/usr/bin/env bash
# Select the latest available artifact for every planned variant across attempts.
set -euo pipefail

: "${GH_REPO:?}"
: "${GITHUB_RUN_ID:?}"
: "${GITHUB_RUN_ATTEMPT:?}"
: "${EXPECTED_PACKAGE_VARIANTS:?}"

listing="$(timeout 45 gh api --paginate --slurp \
  "repos/${GH_REPO}/actions/runs/${GITHUB_RUN_ID}/artifacts?per_page=100")"
selected="$(jq -ce --argjson expected "$EXPECTED_PACKAGE_VARIANTS" \
  --arg run "$GITHUB_RUN_ID" --argjson current_attempt "$GITHUB_RUN_ATTEMPT" '
  if ($expected | length == 0 or length != (unique | length)) then
    error("Empty or duplicate expected package variants")
  else
    [ .[].artifacts[] | select(.expired == false)
      | (.name | capture("^kernel-package-" + $run + "-(?<attempt>[1-9][0-9]*)-(?<variant>[A-Za-z0-9-]+)$")) as $parts
      | {id, name, variant: $parts.variant, attempt: ($parts.attempt | tonumber)}
      | select(.attempt <= $current_attempt)
    ] as $packages
    | [ $expected[] as $variant
        | ([$packages[] | select(.variant == $variant)] | max_by([.attempt, .id]))
          // error("Missing release package for " + $variant)
      ]
  end
' <<< "$listing")"

download_path="$(jq -r 'if length == 1 then "release-packages/" + .[0].name else "release-packages" end' <<< "$selected")"
{
  echo "artifact_ids=$(jq -r 'map(.id | tostring) | join(",")' <<< "$selected")"
  echo "download_path=$download_path"
  echo "artifacts=$selected"
} >> "${GITHUB_OUTPUT:?}"
