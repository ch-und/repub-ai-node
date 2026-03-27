#!/bin/bash

SERVER_IP="system-comparing-geography-competent.trycloudflare.com"
VALOPER="raivaloper1rw4x7l8k0aec30wr2aqp6wn46c5ejtwx3xcky8"
WALLET="rai1rw4x7l8k0aec30wr2aqp6wn46c5ejtwxknct03"
NODE="http://95.111.254.170:26657"
CHAIN_ID="raitestnet_77701-1"
JOBS_DIR="/var/lib/republic/jobs"
JOB_FEE="5000000000000000arai"


echo "Full Auto started with thermal protection..."

while true; do
  SERVER_IP=$(cat /home/lyhaithanh/tunnel-url.txt | sed 's|https://||')
  # Ag control
  BLOCK=$(curl -s http://95.111.254.170:26657/status 2>/dev/null | jq -r ".result.sync_info.latest_block_height" 2>/dev/null)
  if [ -z "$BLOCK" ] || [ "$BLOCK" = "null" ]; then
    echo "AG issue detected, block is empty. 60 seconds wait..."
    sleep 60
    continue
  fi
  echo "Block: $BLOCK"

  # Temperature control
  TEMP=$(nvidia-smi --query-gpu=temperature.gpu --format=csv,noheader,nounits 2>/dev/null)
  echo "GPU Temp: ${TEMP}C"

  if [ -n "$TEMP" ] && [ "$TEMP" -ge 85 ]; then
    echo "CRITICAL: ${TEMP}C - 5 wait a few minutes..."
    sleep 300
    continue
  elif [ -n "$TEMP" ] && [ "$TEMP" -ge 80 ]; then
    echo "HOT: ${TEMP}C - 3 wait a few minutes..."
    sleep 180
    continue
  elif [ -n "$TEMP" ] && [ "$TEMP" -ge 75 ]; then
    echo "WARM: ${TEMP}C - 90 seconds wait..."
    WAIT=90
  else
    echo "COOL: ${TEMP}C - Normal speed"
    WAIT=30
  fi

  echo "Submitting new job..."
  TX=$(republicd tx computevalidation submit-job \
    $VALOPER \
    republic-llm-inference:latest \
    https://$SERVER_IP/upload \
    https://$SERVER_IP/result \
    example-verification:latest \
    $JOB_FEE \
    --from validator \
    --home $HOME/.republicd \
    --chain-id $CHAIN_ID \
    --gas auto \
    --gas-adjustment 1.5 \
    --gas-prices 1000000000arai \
    --node $NODE \
    --keyring-backend test \
    -y 2>/dev/null | grep txhash | awk '{print $2}')
  echo "TX: $TX"

  if [ -z "$TX" ]; then
    echo "TX is empty, AG issue might be present. 30 seconds wait..."
    sleep 30
    continue
  fi

  sleep 15

  JOB_ID=$(republicd query tx $TX --node $NODE -o json 2>/dev/null | \
    jq -r '.events[] | select(.type=="job_submitted") | .attributes[] | select(.key=="job_id") | .value')
  echo "Job ID: $JOB_ID"

  if [ -z "$JOB_ID" ]; then
    echo "Job ID not found, skipping..."
    sleep 30
    continue
  fi

  RESULT_FILE="$JOBS_DIR/$JOB_ID/result.bin"
  mkdir -p $JOBS_DIR/$JOB_ID

  timeout 60 docker run --rm --gpus all \
    -v $JOBS_DIR/$JOB_ID:/output \
    republic-llm-inference:latest 2>/dev/null

  if [ $? -ne 0 ]; then
    echo "Docker error for job $JOB_ID, skipping..."
    sleep 30
    continue
  fi

  echo "Inference done for job $JOB_ID"

  if [ -f "$RESULT_FILE" ]; then
    SHA256=$(sha256sum $RESULT_FILE | awk '{print $1}')

    republicd tx computevalidation submit-job-result \
      $JOB_ID \
      https://$SERVER_IP/$JOB_ID/result.bin \
      example-verification:latest \
      $SHA256 \
      --from validator \
      --home $HOME/.republicd \
      --chain-id $CHAIN_ID \
      --gas 300000 \
      --gas-prices 1000000000arai \
      --node $NODE \
      --keyring-backend test \
      --generate-only 2>/dev/null > /tmp/tx_unsigned.json

    python3 -c "
import bech32, json
tx = json.load(open('/tmp/tx_unsigned.json'))
_, data = bech32.bech32_decode('$WALLET')
valoper = bech32.bech32_encode('raivaloper', data)
tx['body']['messages'][0]['validator'] = valoper
json.dump(tx, open('/tmp/tx_unsigned.json', 'w'))
print('Fixed:', valoper)
"

    republicd tx sign /tmp/tx_unsigned.json \
      --from validator \
      --home $HOME/.republicd \
      --chain-id $CHAIN_ID \
      --node $NODE \
      --keyring-backend test \
      --output-document /tmp/tx_signed.json 2>/dev/null

    republicd tx broadcast /tmp/tx_signed.json \
      --node $NODE \
      --chain-id $CHAIN_ID 2>/dev/null | grep txhash | \
      awk '{print "Job '$JOB_ID' submitted! TX: "$2}'

    sleep 15
  fi

  echo "Waiting ${WAIT} seconds..."
  sleep $WAIT
done
