# Dukan CI/CD (Jenkins multibranch, PM2, two servers)

Frontend (React/Vite, PM2 `serve` on port 4012) and API (Express at the repo root, PM2).
Branch `main` deploys to production (https://dukan.education1.uk). There is no testing site.

One `Jenkinsfile` and one Jenkins job, `Dukan`, on server002. It replaces the job
`Dukan-Deploy` and the file `Jenkinsfile.production`. Folders, ports, PM2 names and `.env`
names stay as they were.

| Stage | What it does | Branches |
|---|---|---|
| 01 Checkout | The pushed commit | all |
| 02 Credential scan | Gitleaks looks for passwords, keys and tokens in the committed files, comments included. A find stops the build | all |
| 02 Build | `.env` files straight from Env Manager on server001, then packages and frontend build in the Jenkins workspace | all (`.env` only `main`) |
| 03 Test | Checks that every backend file loads; lint and `npm audit` only report. The health check covers page and API (`/health`), not the database (Dukan has no database route) | all |
| 03 Code quality | SonarQube report, only when `DUKAN_SONAR_ENABLED=true`. It does not block yet, Dukan has no tests | all |
| 04 Approve | A person clicks **Deploy** | `main` |
| 05 Deploy server002 | Save the running release, go live, check page and API | `main` |
| 06 Deploy server003 | The same build and deploy on server003 | `main` |
| 07 Monitor | Check both servers again, production for 5 minutes | `main` |

| When | Then |
|---|---|
| Env Manager does not answer, or the build fails | The pipeline stops, nothing was changed |
| A deploy or check fails on either server, or the build is stopped | Both servers go back to the commit, frontend and `.env` files they ran before |
| It was the first deploy on server003 | The app is stopped there |

A rollback does not undo database changes. The next push takes the current `.env` files again.

## Speed

| What | How |
|---|---|
| Clone | Only the last commit (`depth 1`). server003 accepts that push (`receive.shallowUpdate`); the live copy takes it with `fetch --update-shallow` |
| Downloads | npm cache in `$JENKINS_HOME/.cache/npm` on server002 and `~/.npm` on server003, kept between builds |
| At the same time | Credential scan next to the build; backend packages next to the frontend build; the test steps |
| Newer push | It stops an older build of the same branch that has not started its deploy yet (`milestone`). A started deploy always finishes |
| Docs | Not skipped: every push builds, also when only `.md` or `docs/` changed |

## Two servers

- Reminder mails: the scheduler runs on both servers, but a MySQL lock (`src/utils/runOnOneServer.js`)
  lets only one send each minute, so nobody gets a mail twice.
- The hourly mail limit (`MAX_EMAILS_PER_HOUR`) and the request rate limits are kept in memory,
  so they count per server.
- NGINX on server001 sends `dukan.education1.uk` and `api.dukan.education1.uk` to server002 only today.
  server003 gets the same release, but takes traffic only once NGINX also lists it.

## Files

| File | Use |
|---|---|
| `app.sh` | Everything special about Dukan: folders, ports, names. The other scripts are the same in every repo |
| `build.sh` | `.env` files and build |
| `secrets.sh`, `gitleaks.toml` | Credential scan and its rules, also the same in every repo. Runs in Docker on server002 |
| `deploy.sh` | Go live and rollback on the server it runs on |
| `server003.sh` | Sends the commit to server003 over SSH and runs `build.sh` and `deploy.sh` there |
| `health.sh` | Page and API check |
| `github.sh` | Commit status and the Deployments list on GitHub |

On each server `/var/lib/jenkins/releases/dukan-production/` holds the rollback copy and the name
of the current release.

## Setup, once

1. Both servers: `sudo bash setup.sh` (from the folder `pipelines`). It adds the command `env-get`,
   on server002 the identity of server003, and on server003 the folders, firewall rules and mail address.
2. Env Manager: tick server003 for the `.env` files `dukan-frontend.env` and `dukan-backend.env`.
3. Jenkins: disable the old job `Dukan-Deploy` first, then New Item, Multibranch Pipeline, name `Dukan`, Git
   `git@github.com:MotoBwi/Dukan.git`, discover branches, script path `Jenkinsfile`.
4. Jenkins global properties: `DUKAN_RELEASE_APPROVERS` (user ids who may approve production).
5. GitHub webhook: the push event to `/git/notifyCommit` of Jenkins, as for PTW.

## By hand, on a server as user jenkins

    jenkins/health.sh production
    jenkins/deploy.sh rollback production <release>     # <release> as shown in the Jenkins log
