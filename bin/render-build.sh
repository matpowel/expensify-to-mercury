#!/usr/bin/env bash
# Render build step (see render.yaml). Migrations run in preDeployCommand.
set -o errexit

bundle install
bin/rails assets:precompile
bin/rails assets:clean
