// Dukan CI/CD: one multibranch pipeline (job "Dukan") on server002. No Docker: PM2.
// Setup and details: jenkins/README.md.
//
// Every branch runs 01-03 (build and tests, nothing deployed).
//   main    -> deploys to production (https://dukan.education1.uk) after a person approves.
// Dukan has no testing site.
// A deploy goes to server002 first and then, with the same steps, to server003. If anything
// fails on either server, both go back to the release they ran before.
//
// Speed: only the last commit is cloned, npm downloads are cached between builds, and
// independent steps run at the same time. A newer push on the same branch stops an older
// build, but only before its deploy starts: a deploy that has begun always finishes.

def DEPLOY_ENVS = [main: 'production']

def gh(String args) {
  // GitHub reporting never fails a build (jenkins/github.sh only warns).
  try {
    withCredentials([string(credentialsId: 'github-status-token', variable: 'GH_TOKEN')]) {
      return sh(returnStdout: true, script: "jenkins/github.sh ${args}").trim()
    }
  } catch (e) {
    echo "WARNING: GitHub report failed: ${e}"
    return ''
  }
}

def commitStatus(String state, String context, String description) {
  echo gh("commit-status ${env.GIT_SHA} ${state} '${context}' '${description}'")
}

def buildPassed() {
  if (!env.BUILD_OK) {
    commitStatus('success', 'Jenkins / Build', 'Build and checks passed')
    env.BUILD_OK = 'true'
  }
}

pipeline {
  agent any
  options {
    timestamps()
    buildDiscarder(logRotator(numToKeepStr: '30'))
    timeout(time: 4, unit: 'HOURS')   // includes the wait for production approval
  }
  environment {
    // Outside the workspace, so it survives cleanWs and the next build downloads nothing it already has.
    npm_config_cache = "${env.JENKINS_HOME}/.cache/npm"
  }

  stages {
    stage('01 Checkout') {
      steps {
        // A newer build that gets here stops older builds of this branch that are still before their deploy.
        milestone(1)
        checkout([$class: 'GitSCM', branches: scm.branches, userRemoteConfigs: scm.userRemoteConfigs,
          extensions: [cloneOption(shallow: true, depth: 1, noTags: true, honorRefspec: true)]])
        script {
          env.GIT_SHA = sh(returnStdout: true, script: 'git rev-parse HEAD').trim()
          env.DEPLOY_ENV = DEPLOY_ENVS[env.BRANCH_NAME] ?: ''
          env.RELEASE = "${env.BUILD_NUMBER}-${env.GIT_SHA.take(8)}"
          currentBuild.displayName = "#${env.BUILD_NUMBER} ${env.GIT_SHA.take(8)}${env.DEPLOY_ENV ? ' ' + env.DEPLOY_ENV : ''}"
          commitStatus('pending', 'Jenkins / Build', 'Build started')
        }
      }
    }

    stage('02 Scan and build') {
      parallel {
        stage('credential scan') {
          // Passwords, keys or tokens in the code or in comments stop the build, on every branch.
          steps { sh 'jenkins/secrets.sh' }
        }
        stage('build') {
          // main gets its .env files from Env Manager. No answer = the pipeline stops.
          steps { sh 'jenkins/build.sh $DEPLOY_ENV' }
        }
      }
    }

    stage('03 Test') {
      parallel {
        stage('backend files') {
          // Dukan has no tests yet. This finds files that cannot even be loaded.
          steps { sh 'git ls-files -z "src/*.js" "scripts/*.js" | xargs -0 -n1 node --check' }
        }
        stage('reports') {
          // Report only: the known findings must be fixed before this can block.
          steps {
            sh '''
              (cd frontend && npm run lint --silent > "$WORKSPACE/lint.txt" 2>&1) || { echo "WARNING: lint"; tail -3 "$WORKSPACE/lint.txt"; }
              npm audit --omit=dev --audit-level=high || echo "WARNING: backend npm audit found high issues"
              (cd frontend && npm audit --omit=dev --audit-level=high) || echo "WARNING: frontend npm audit found high issues"
            '''
          }
        }
      }
    }

    stage('03 Code quality') {
      // SonarQube project "dukan" (https://sonar.quantumhash.me). On when the global property
      // DUKAN_SONAR_ENABLED=true. Report only until Dukan has tests, then set qualitygate.wait=true.
      when { expression { env.DUKAN_SONAR_ENABLED == 'true' } }
      steps {
        catchError(buildResult: 'SUCCESS', stageResult: 'UNSTABLE') {
          withSonarQubeEnv(installationName: 'sonarqube', credentialsId: 'sonarqube-dukan-token') {
            sh '''SONAR_USER_HOME="$WORKSPACE/.cache/sonar" npx --yes @sonar/scan@4 \
                -Dsonar.projectKey=dukan -Dsonar.projectName=Dukan \
                -Dsonar.sources=src,scripts,frontend/src \
                -Dsonar.exclusions=**/node_modules/** \
                -Dsonar.qualitygate.wait=false'''
          }
        }
      }
    }

    stage('04 Approve') {
      when { expression { env.DEPLOY_ENV == 'production' } }
      steps {
        script { buildPassed() }
        // Who: Jenkins user ids in the global property DUKAN_RELEASE_APPROVERS (comma-separated).
        // If it is missing, only Jenkins admins can approve.
        // An older build still waiting here is stopped once a newer one reaches this point.
        milestone(2)
        timeout(time: 2, unit: 'HOURS') {
          input message: "Deploy ${env.GIT_SHA.take(8)} to Dukan production (both servers)?", ok: 'Deploy',
            submitter: (env.DUKAN_RELEASE_APPROVERS ?: 'dukan-release')
        }
      }
    }

    stage('05 Deploy server002') {
      when { expression { (env.DEPLOY_ENV ?: '') != '' } }
      steps {
        // Last point where a newer build may stop this one. After it the deploy always finishes.
        milestone(3)
        script {
          buildPassed()
          env.DEPLOY_STARTED = 'true'
          commitStatus('pending', 'Jenkins / Deployment', "Deploying to ${env.DEPLOY_ENV}")
          env.GH_DEPLOY_ID = gh("deploy-create ${env.DEPLOY_ENV} ${env.GIT_SHA}")
          if (env.GH_DEPLOY_ID) { echo gh("deploy-status ${env.GH_DEPLOY_ID} in_progress ${env.DEPLOY_ENV}") }
        }
        sh 'jenkins/deploy.sh deploy "$DEPLOY_ENV" "$RELEASE"'
      }
    }

    stage('06 Deploy server003') {
      when { expression { (env.DEPLOY_ENV ?: '') != '' } }
      steps {
        script { env.SERVER003_STARTED = 'true' }
        sh 'jenkins/server003.sh deploy "$DEPLOY_ENV" "$RELEASE"'
      }
    }

    stage('07 Monitor') {
      when { expression { (env.DEPLOY_ENV ?: '') != '' } }
      steps {
        script {
          // Production is watched for DUKAN_WATCH_MINUTES (default 5) on both servers; testing only once.
          env.WATCH = env.DEPLOY_ENV == 'production' ? (env.DUKAN_WATCH_MINUTES ?: '5') : '0'
          parallel(
            server002: { sh 'jenkins/health.sh "$DEPLOY_ENV" "$WATCH"' },
            server003: { sh 'jenkins/server003.sh health "$DEPLOY_ENV" "$WATCH"' }
          )
          env.DEPLOY_DONE = 'true'
          if (env.GH_DEPLOY_ID) { echo gh("deploy-status ${env.GH_DEPLOY_ID} success ${env.DEPLOY_ENV}") }
          commitStatus('success', 'Jenkins / Deployment', "Deployed to ${env.DEPLOY_ENV} on both servers")
        }
      }
    }
  }

  post {
    success {
      script { buildPassed() }
    }
    unsuccessful {
      // Also runs when someone stops the build.
      script {
        if (env.DEPLOY_STARTED && !env.DEPLOY_DONE) {
          echo "Deploy ${env.RELEASE} failed: both servers go back to the release before it"
          def back3 = !env.SERVER003_STARTED ||
            sh(returnStatus: true, script: 'jenkins/server003.sh rollback "$DEPLOY_ENV" "$RELEASE"') == 0
          def back2 = sh(returnStatus: true, script: 'jenkins/deploy.sh rollback "$DEPLOY_ENV" "$RELEASE"') == 0
          echo "Back on the previous release: server002 ${back2 ? 'yes' : 'NO, CHECK IT'}, server003 ${back3 ? 'yes' : 'NO, CHECK IT'}"
          currentBuild.description = (back2 && back3) ? 'rolled back on both servers' : 'ROLLBACK FAILED, check the servers'
          if (env.GH_DEPLOY_ID) { echo gh("deploy-status ${env.GH_DEPLOY_ID} failure ${env.DEPLOY_ENV}") }
          commitStatus('failure', 'Jenkins / Deployment', 'Deployment failed')
        } else if (env.GIT_SHA && !env.BUILD_OK) {
          commitStatus('failure', 'Jenkins / Build', 'Build or checks failed')
        }
        // Approval refused or timed out: the build stays reported as passed, nothing was deployed.
      }
    }
    cleanup {
      // Last, so the rollback and the GitHub reports can still use the workspace.
      cleanWs(deleteDirs: true, notFailBuild: true)
    }
  }
}
