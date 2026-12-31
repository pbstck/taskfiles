# template

This is a template used to create a new repository

:warning: DO NOT USE IT DIRECTLY BUT USE THE MANUAL WORKFLOW LOCATED [HERE](https://github.com/pbstck/pubstack/actions/workflows/create-repository.yaml) :warning:

## What is included in it 
Template of Makefile, infra with assume role, CI, CD, lint-pr-title action

## What do I need to do

replace all "REPLACE_ME" or "TODO" in all files
You need to :
- modify [CI.yaml](.github/workflows/CI.yaml) to match your language
- modify the [Makefile](./Makefile), especially following goal :
  - build
  - test
  - lint/check
  - lint/format
  - run
  - deliver
  - _retrieve_artifacts

## infra-approved.yml

Terraform tasks for an app that uses `CD-taskfile` of `pbstck/actions` with `app_roles: true`. In prod, the deploy applies
only the plan that a person approved. The plan file contains secrets, thus only a hash of its changes goes from the job
`plan` to the job `deploy`.

| Task | Use |
|---|---|
| `plan` | Shows the plan and gives its fingerprint to the workflow |
| `deploy` | Applies with no comparison, for a stage that has no approval (dev) |
| `deploy-approved` | Makes the plan again. If its fingerprint is not `APPROVED_PLAN_FINGERPRINT`, it applies nothing |

An app that uses `global.yml` changes `infra.yml` to `infra-approved.yml`: this file also has the tasks `terraform/plan`,
`terraform/apply` and `lint/*` of `infra.yml`. It also needs `app_roles: true` in its CD, and `*.tfplan` in its
`.gitignore`. `terraform/apply` applies with no comparison in dev, and only the approved plan in every other stage.
`PLAN_PATH` has no effect.

Each task needs `STAGE`, the name of the Terraform workspace. The Terraform code must have the variable `git_revision`.

```yaml
includes:
  infra:
    taskfile: https://raw.githubusercontent.com/pbstck/taskfiles/v1/taskfile/infra-approved.yml
    dir: ./infra

tasks:
  plan/dev:
    cmds: [{ task: infra:plan, vars: { STAGE: dev } }]
  deploy/dev:
    cmds: [{ task: infra:deploy, vars: { STAGE: dev } }]
  plan/prod:
    cmds: [{ task: infra:plan, vars: { STAGE: prod } }]
  deploy/prod:
    cmds: [{ task: infra:deploy-approved, vars: { STAGE: prod } }]
```

Add `*.tfplan` to the `.gitignore` of the app.

If a release changes the calculation of the fingerprint between `plan` and `deploy`, the deploy refuses the plan. Use
**Re-run all jobs**.

To run the tests: `./test/infra-approved.test.sh`. They need `task`, `terraform`, `jq` and `shasum`, and no cloud account.
