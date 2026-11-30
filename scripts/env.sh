# Source this OFF CAMERA from the repo folder, in the terminal you will record in:
#   cd ~/Documents/Multi-AZ-Auto-Scaling-Fleet && source scripts/env.sh
# It makes every terraform command you type hide account numbers and your computer user name.
# It works in zsh and bash. Prompts such as "Enter a value:" still appear normally.
export AWS_PAGER=""
export AWS_DEFAULT_REGION="eu-north-1"
export FLEET_MASK="$PWD/scripts/mask.py"
terraform() { ( set -o pipefail; command terraform "$@" 2>&1 | python3 "$FLEET_MASK" ); }
echo "env ready: terraform output is masked in this terminal"
