Với trạng thái hiện tại của bạn, mô hình hợp lý là:

- Máy A: chỉ chạy `validator` + RPC/API/indexer.
- Máy B: chạy `compute loop` + Docker GPU + HTTP file server + Cloudflare Tunnel.

Mình sẽ viết theo đúng mô hình đó, bám theo repo này nhưng tinh chỉnh lại cho sạch hơn.

**Kiến trúc mong muốn**
- Máy A giữ validator online, ký giao dịch, expose RPC.
- Máy B dùng GPU để chạy inference.
- Máy B public file kết quả qua `http.server` + `cloudflared`.
- Máy B gửi giao dịch `submit-job` và `submit-job-result` về chain qua RPC của máy A.

**Thông tin bạn đã có**
```bash
RPC_ADDR="http://95.111.254.170:26657"
WALLET="rai1rw4x7l8k0aec30wr2aqp6wn46c5ejtwxknct03"
VALOPER="raivaloper1rw4x7l8k0aec30wr2aqp6wn46c5ejtwx3xcky8"
IP_VPS=95.111.254.170
```

## Máy A: VPS validator

Máy A hiện đã chạy mượt, nên mục tiêu là chỉ xác nhận lại vài thứ để máy B dùng được ổn định.

### Bước 1: xác nhận RPC/API đang mở ngoài internet
Trên máy A, kiểm tra:
```bash
curl http://95.111.254.170:26657/status
curl http://95.111.254.170:1317/cosmos/base/tendermint/v1beta1/syncing
```

Nếu có reverse proxy/firewall thì mở tối thiểu:
- `26657` cho RPC
- `1317` cho API nếu cần
- `26656` chỉ mở nếu cần p2p ngoài

### Bước 2: xác nhận node không `catching_up`
```bash
curl -s http://95.111.254.170:26657/status | jq '.result.sync_info'
```
Bạn cần thấy:
- `catching_up: false`

### Bước 3: xác nhận validator đúng địa chỉ
```bash
republicd query staking validator raivaloper1rw4x7l8k0aec30wr2aqp6wn46c5ejtwx3xcky8 --node http://95.111.254.170:26657
```

### Bước 4: nếu máy B sẽ ký giao dịch, chuẩn bị key cho máy B
Repo này đang để `full-auto.sh` dùng:
- `republicd tx ... --from validator`
- `--keyring-backend test`

Nghĩa là máy B phải có key của ví validator, hoặc ít nhất có key đủ quyền để submit job/result.

Bạn có 2 hướng:
1. Import key validator sang máy B để máy B tự ký.
2. Dùng remote signing/custom flow.
  
Với repo hiện tại, thực tế nhất là hướng 1.

### Bước 5: giữ nguyên vai trò máy A
Máy A không cần chạy:
- `full-auto.sh`
- `cloudflared`
- `http.server`
- inference container

Máy A chỉ cần:
- validator
- RPC/API/indexer
- uptime ổn định

---

## Máy B: Ubuntu local có GPU

Đây là máy chạy compute thật sự.

### Bước 1: cài dependency hệ thống
```bash
sudo apt update
sudo apt install -y curl git jq wget python3 python3-pip docker.io ca-certificates
```

Nếu chưa có NVIDIA runtime:
```bash
nvidia-smi
```
Phải thấy GPU hiện ra trước khi đi tiếp.

### Bước 2: cài Docker GPU support
Nếu `docker run --gpus all ...` chưa dùng được, cài `nvidia-container-toolkit`.

Kiểm tra nhanh:
```bash
sudo docker run --rm --gpus all nvidia/cuda:12.3.1-base-ubuntu22.04 nvidia-smi
```

Nếu lệnh này fail thì cần xử lý Docker GPU trước, vì compute sẽ không chạy được.

### Bước 3: clone repo
```bash
git clone <repo-url> ~/republic-ai-node
cd ~/republic-ai-node
```

### Bước 4: cài `republicd` trên máy B
Máy B cần CLI `republicd` để:
- query chain
- submit tx
- broadcast result

Bạn có thể cài giống `SETUP.md`, hoặc copy binary từ máy A sang. Sau đó kiểm tra:
```bash
republicd version
```

### Bước 5: import ví lên máy B
Máy B phải có key tương ứng với:
```bash
WALLET="rai1rw4x7l8k0aec30wr2aqp6wn46c5ejtwxknct03"
```

Ví dụ:
```bash
republicd keys add validator --recover --keyring-backend test
```

Kiểm tra lại:
```bash
republicd keys show validator -a --keyring-backend test
```
Địa chỉ phải đúng:
```bash
rai1rw4x7l8k0aec30wr2aqp6wn46c5ejtwxknct03
```

### Bước 6: tạo thư mục output job
```bash
sudo mkdir -p /var/lib/republic/jobs
sudo chown -R $USER:$USER /var/lib/republic/jobs
```

### Bước 7: bật HTTP server local trên máy B
Repo có sẵn service `systemd/republic-http.service`. Bạn sửa `User=` thành user thật của máy B, rồi cài service.

Nội dung cần tương đương:
```ini
[Unit]
Description=Republic Jobs HTTP Server
After=network.target

[Service]
User=YOUR_USER
WorkingDirectory=/var/lib/republic/jobs
ExecStart=/usr/bin/python3 -m http.server 8080
Restart=always

[Install]
WantedBy=multi-user.target
```

Cài và chạy:
```bash
sudo cp systemd/republic-http.service /etc/systemd/system/republic-http.service
sudo systemctl daemon-reload
sudo systemctl enable --now republic-http.service
```

Test:
```bash
curl http://localhost:8080
```

### Bước 8: cài Cloudflare Tunnel trên máy B
Cần có `cloudflared`:
```bash
cloudflared --version
```

Nếu chưa có, cài `cloudflared` rồi mới tiếp tục.

### Bước 9: chuẩn hóa `start-tunnel.sh`
Repo hiện hard-code `/home/erhn/...`, nên trên máy B bạn phải sửa lại cho đúng user/path của bạn.

Các chỗ cần sửa trong `scripts/start-tunnel.sh`:
- `/home/erhn/tunnel-url.txt`
- `/home/erhn/full-auto.sh`
- `/home/erhn/full-auto.log`

Nên đổi theo thư mục thật, ví dụ:
- `/home/ubuntu/tunnel-url.txt`
- `/home/ubuntu/republic-ai-node/scripts/full-auto.sh`

### Bước 10: cài service Cloudflare Tunnel
Sửa `systemd/cloudflare-tunnel.service`:
- `User=YOUR_USER`
- `ExecStart=/home/YOUR_USER/republic-ai-node/scripts/start-tunnel.sh`

Cài và chạy:
```bash
sudo cp systemd/cloudflare-tunnel.service /etc/systemd/system/cloudflare-tunnel.service
sudo systemctl daemon-reload
sudo systemctl enable --now cloudflare-tunnel.service
```

Kiểm tra:
```bash
cat ~/tunnel-url.txt
```
Bạn phải thấy URL kiểu:
```bash
https://xxxxx.trycloudflare.com
```

### Bước 11: sửa `full-auto.sh` cho đúng môi trường của bạn
Đây là bước quan trọng nhất. Trong `scripts/full-auto.sh`, sửa ít nhất các biến đầu file:

```bash
VALOPER="raivaloper1rw4x7l8k0aec30wr2aqp6wn46c5ejtwx3xcky8"
WALLET="rai1rw4x7l8k0aec30wr2aqp6wn46c5ejtwxknct03"
NODE="http://95.111.254.170:26657"
CHAIN_ID="raitestnet_77701-1"
JOBS_DIR="/var/lib/republic/jobs"
JOB_FEE="5000000000000000arai"
```

Lưu ý:
- `NODE` nên trỏ về RPC máy A của bạn, không dùng `tcp://localhost:43657` nữa.
- `SERVER_IP` có thể để tạm, vì `start-tunnel.sh` sẽ cập nhật lại sau.
- `--home $HOME/.republicd` phải đúng với nơi bạn lưu key trên máy B.
- `--from validator` chỉ đúng nếu key name bạn import là `validator`.

### Bước 12: pull hoặc build image inference
Repo này đang dùng:
```bash
republic-llm-inference:latest
```

Bạn cần đảm bảo image đó tồn tại trên máy B:
```bash
docker image ls | grep republic-llm-inference
```

Nếu chưa có thì clone repo devtools về và build từ đây.
```bash
cd /root/republic-ai-node
git clone https://github.com/RepublicAI/devtools.git

sed -i 's/torch_dtype/dtype/g' $HOME/republic-ai-node/devtools/containers/llm-inference/inference.py

docker build -t republic-llm-inference:latest $HOME/republic-ai-node/devtools/containers/llm-inference
```

Nếu image không tồn tại thì `full-auto.sh` sẽ fail ở bước inference.

### Bước 13: chạy thử thủ công từng lớp
Chạy theo thứ tự:

1. HTTP server:
```bash
systemctl status republic-http.service
```

2. Tunnel:
```bash
systemctl status cloudflare-tunnel.service
cat ~/tunnel-url.txt
```

3. Kiểm tra RPC từ máy B tới máy A:
```bash
curl http://95.111.254.170:26657/status
```

4. Kiểm tra key:
```bash
republicd keys show validator -a --keyring-backend test
```

### Bước 14: chạy `full-auto.sh`
```bash
chmod +x ~/republic-ai-node/scripts/full-auto.sh
nohup ~/republic-ai-node/scripts/full-auto.sh >> ~/full-auto.log 2>&1 &
```

Theo dõi log:
```bash
tail -f ~/full-auto.log
```

Bạn cần thấy lần lượt:
- đọc block height thành công
- lấy nhiệt độ GPU
- submit job
- nhận `TX`
- nhận `JOB_ID`
- chạy docker inference
- tìm thấy `result.bin`
- submit result thành công

### Bước 15: chạy watchdog
Sửa `scripts/watchdog.sh` trước vì file này cũng đang hard-code:
- `~/full-auto.sh`
- `~/full-auto.log`

Nên đổi sang path thật trong repo của bạn, ví dụ:
- `~/republic-ai-node/scripts/full-auto.sh`

Sau đó chạy:
```bash
chmod +x ~/republic-ai-node/scripts/watchdog.sh
nohup ~/republic-ai-node/scripts/watchdog.sh >> ~/watchdog.log 2>&1 &
```

### Bước 16: health check
Bạn cũng cần sửa `scripts/health_check.sh` vì file này hiện đang hard-code:
- `~/full-auto.sh`
- `~/full-auto.log`
- validator address cũ

Sau khi sửa, chạy:
```bash
bash ~/republic-ai-node/scripts/health_check.sh
```

---

## Trình tự vận hành chuẩn sau khi setup xong

Mỗi lần reboot hoặc triển khai lại, thứ tự nên là:

### Trên máy A
1. Kiểm tra validator đã online.
2. Kiểm tra RPC/API còn truy cập được.
3. Xác nhận `catching_up=false`.

### Trên máy B
1. Kiểm tra Docker và GPU hoạt động.
2. Start `republic-http.service`.
3. Start `cloudflare-tunnel.service`.
4. Xác nhận `~/tunnel-url.txt` đã có URL mới.
5. Start `full-auto.sh`.
6. Start `watchdog.sh`.
7. Theo dõi `~/full-auto.log`.

---

## Những chỗ cần sửa trong repo trước khi dùng thật

Với repo hiện tại, mình khuyên bạn sửa 4 nhóm chỗ hard-code trước:

1. `scripts/full-auto.sh`
- `VALOPER`
- `WALLET`
- `NODE`
- `SERVER_IP`
- `JOBS_DIR`

2. `scripts/start-tunnel.sh`
- toàn bộ `/home/erhn/...`

3. `scripts/watchdog.sh`
- toàn bộ `~/full-auto.sh` kiểu cũ
- đường dẫn log
- cách restart `full-auto.sh`

4. `scripts/health_check.sh`
- validator address cũ
- path log cũ
- path script cũ

---

## Khuyến nghị thực tế

Repo này chạy được, nhưng hiện nó hơi “cá nhân hóa” cho môi trường cũ. Với mô hình máy A + máy B của bạn, cách đúng là:

- Máy A chỉ lo chain.
- Máy B chỉ lo compute.
- Máy B dùng RPC của máy A.
- Key ký giao dịch phải có ở máy B nếu vẫn dùng `full-auto.sh` theo thiết kế hiện tại.

