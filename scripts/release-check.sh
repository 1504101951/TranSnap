#!/usr/bin/env bash
set -euo pipefail

workflow="$1"
case "$workflow" in
  dart|macos|windows) ;;
  *) echo "::error::未知验证流程 $workflow"; exit 1 ;;
esac

commit="$(git rev-parse HEAD)"
actions="repos/$GITHUB_REPOSITORY/actions"
run="$(gh api "$actions/workflows/$workflow.yml/runs?head_sha=$commit&status=completed&per_page=100" |
  jq -r --arg commit "$commit" '
    [.workflow_runs[] |
      select(.head_sha == $commit and .head_repository.full_name == env.GITHUB_REPOSITORY) |
      select(.event == "push" or .event == "workflow_dispatch") |
      select(.conclusion == "success" or .conclusion == "failure" or .conclusion == "timed_out" or .conclusion == "startup_failure")
    ] | max_by(.run_number) | select(.) | [.id, .conclusion] | @tsv')"
if [[ -z "$run" ]]; then
  echo "$workflow 在 $commit 缺少验证结果，执行验证"
  exit 0
fi

read -r id conclusion <<< "$run"
url="$GITHUB_SERVER_URL/$GITHUB_REPOSITORY/actions/runs/$id"
if [[ "$conclusion" != success ]]; then
  echo "::error::$workflow 在 $commit 验证未通过 ($conclusion) $url"
  exit 1
fi
if [[ "$workflow" == windows ]]; then
  name="TranSnap-windows-installer-$commit"
  available="$(gh api "$actions/runs/$id/artifacts?name=$name" |
    jq --arg name "$name" --arg commit "$commit" 'any(.artifacts[]; .name == $name and .workflow_run.head_sha == $commit and .expired == false)')"
  if [[ "$available" != true ]]; then
    echo "$name 已过期或不存在，重新构建并验证"
    exit 0
  fi
fi
echo "复用 $workflow 在 $commit 的验证结果 $url"
echo "run-id=$id" >> "$GITHUB_OUTPUT"
