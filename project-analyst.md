# Phân tích repo `republic-ai-node`

## 1. Tổng quan repo

Repo này **không phải một ứng dụng web/backend truyền thống**, mà là một bộ script và tài liệu vận hành dành cho hạ tầng `Republic AI`. Mục tiêu chính của repo là:

- Chạy **validator node** cho mạng `Republic AI`.
- Chạy **compute/inference workload** bằng GPU.
- Tự động hóa vòng đời job: nhận job, xử lý bằng container GPU, rồi gửi kết quả lại lên chain.
- Public kết quả job qua **HTTP server** và **Cloudflare Tunnel**.
- Theo dõi sức khỏe hệ thống bằng script monitoring và dashboard đơn giản.

Nói ngắn gọn: đây là một repo kiểu **DevOps / Node Operations / Automation Toolkit** cho một operator đang vận hành node và compute worker cho Republic AI.

---

## 2. Repo gồm những thành phần nào?

### 2.1. Tài liệu hướng dẫn

Các file tài liệu chính:

- `README.md`
- `SETUP.md`
- `MIGRATION.md`
- `TROUBLESHOOTING.md`
- `docs/PRO_SETUP.md`
- `docs/AUTO-COMPUTE.md`
- `docs/WSL2-GUIDE.md`
- `docs/TROUBLESHOOTING.md`

Vai trò:

- Giải thích cách cài node `republicd`.
- Hướng dẫn setup validator, compute, watchdog, monitoring.
- Mô tả mô hình triển khai kết hợp **VPS + WSL2 + GPU**.

### 2.2. Validator node

Thành phần liên quan:

- `SETUP.md`
- `docker-compose.yml` phần `validator`
- các lệnh `republicd`
- `cosmovisor` được mô tả trong `SETUP.md`

Vai trò:

- Chạy node blockchain của Republic AI.
- Đồng bộ chain.
- Duy trì trạng thái validator.
- Ký và broadcast các giao dịch liên quan đến compute job.

Lưu ý:

- `SETUP.md` cho thấy node chạy theo hướng **native/systemd + cosmovisor**.
- `docker-compose.yml` lại mô tả thêm một service `validator` dạng container.
- Điều này cho thấy repo đang chứa **nhiều phương án triển khai**, không chỉ một cách duy nhất.

### 2.3. Compute/GPU execution

Thành phần chính:

- `scripts/full-auto.sh`
- `scripts/auto_compute.sh`
- `docker-compose.yml` phần `gpu-miner`
- image `republic-llm-inference:latest`

Vai trò:

- Thực thi workload GPU trong container Docker.
- Tạo job compute hoặc xử lý job được chỉ định.
- Sinh ra file kết quả, điển hình là `result.bin`.

Trong repo này, **`full-auto.sh` là script nghiệp vụ quan trọng nhất** vì nó điều phối gần như toàn bộ quy trình compute tự động.

### 2.4. HTTP server để public file kết quả

Thành phần:

- `systemd/republic-http.service`

Vai trò:

- Chạy `python3 -m http.server 8080` tại thư mục job output.
- Public file kết quả để bên ngoài có thể tải được.

Thư mục làm việc hiện được cấu hình là:

- `/var/lib/republic/jobs`

Tức là mỗi job sẽ có thể sinh output ở dạng:

- `/var/lib/republic/jobs/<job_id>/result.bin`

và sau đó được public qua HTTP.

### 2.5. Cloudflare Tunnel

Thành phần:

- `systemd/cloudflare-tunnel.service`
- `scripts/start-tunnel.sh`

Vai trò:

- Tạo một public URL tạm thời kiểu `trycloudflare.com`.
- Trỏ URL đó về local HTTP server `http://localhost:8080`.
- Ghi URL mới vào file `~/tunnel-url.txt`.
- Cập nhật lại `SERVER_IP` trong `full-auto.sh`.
- Restart `full-auto.sh` để các job mới sử dụng đúng endpoint public.

Đây là lớp giúp chain hoặc bên ngoài có thể tải file kết quả từ máy operator.

### 2.6. Watchdog và health check

Thành phần:

- `scripts/watchdog.sh`
- `scripts/health_check.sh`

Vai trò:

- Kiểm tra các process quan trọng như:
  - `full-auto.sh`
  - `cloudflared`
  - `http.server`
- Nếu process chết thì tự khởi động lại.
- In ra trạng thái hệ thống, GPU, validator, endpoint tunnel.

Nói cách khác, đây là lớp **self-healing / auto-recovery** khá đơn giản bằng Bash.

### 2.7. Monitoring và dashboard

Thành phần:

- `monitoring/gpu_tracker.py`
- `monitoring/update_status.sh`
- `monitoring/dashboard.html`
- `monitoring/status.json`

Vai trò:

- Đọc trạng thái GPU bằng `nvidia-smi`.
- Lấy trạng thái node từ VPS qua SSH.
- Kết hợp thông tin WSL + VPS rồi ghi ra `status.json`.
- `dashboard.html` đọc `status.json` để hiển thị bảng điều khiển local.

Mô hình này phản ánh repo đang được thiết kế cho môi trường **hybrid**:

- `VPS`: chạy validator node.
- `WSL2` hoặc máy cục bộ có GPU: chạy compute loop.

---

## 3. Repo này làm gì?

Về bản chất, repo này phục vụ bài toán sau:

1. Operator chạy một **validator node Republic AI**.
2. Operator dùng GPU để chạy **AI inference / compute jobs**.
3. Hệ thống tự:
   - submit job lên chain,
   - chạy container inference,
   - tạo file kết quả,
   - public file kết quả qua HTTP + Cloudflare Tunnel,
   - gửi transaction xác nhận kết quả trở lại chain.
4. Watchdog và monitoring giúp hệ thống chạy bền hơn trong thời gian dài.

Nói theo ngôn ngữ vận hành:

- Đây là một repo **automation cho node operator**.
- Nó kết hợp **blockchain validator operations** và **GPU compute execution**.
- Nó tối ưu cho việc chạy tự động, lâu dài, ít can thiệp thủ công.

---

## 4. Thành phần nào là “trung tâm” của hệ thống?

Nếu nhìn theo luồng thực thi thực tế, 3 thành phần trung tâm là:

### 4.1. `republicd`

Đây là binary blockchain node/CLI dùng để:

- chạy node,
- truy vấn chain,
- submit transaction,
- broadcast kết quả job.

### 4.2. `scripts/full-auto.sh`

Đây là vòng lặp tự động nghiệp vụ chính. Script này:

- kiểm tra chain còn sống không,
- đọc URL tunnel hiện tại,
- kiểm tra nhiệt độ GPU,
- submit compute job,
- chạy inference bằng Docker,
- hash file kết quả,
- tạo transaction submit result,
- ký rồi broadcast lên chain,
- ngủ một khoảng thời gian rồi lặp lại.

### 4.3. `Cloudflare Tunnel + HTTP server`

Bộ đôi này giải quyết việc:

- biến file kết quả local thành một URL public để hệ thống bên ngoài truy cập được.

Nếu thiếu phần này thì compute job có thể chạy xong nhưng endpoint kết quả sẽ không truy cập được.

---

## 5. Trình tự thực hiện như thế nào?

Phần này mô tả trình tự tổng thể từ lúc cài đặt đến lúc hệ thống hoạt động.

### Giai đoạn 1: Chuẩn bị môi trường

Theo `SETUP.md` và `scripts/install.sh`, cần cài:

- dependencies hệ thống
- Go
- Docker
- binary `republicd`
- thư mục dữ liệu và script cần thiết

Trong thực tế repo này có 2 phong cách setup:

- **kiểu tài liệu đầy đủ** trong `SETUP.md`
- **kiểu cài nhanh** bằng `scripts/install.sh`

### Giai đoạn 2: Khởi tạo validator node

Thực hiện:

1. `republicd init`
2. tải `genesis.json`
3. cấu hình peers
4. cấu hình port
5. cài service `republicd`
6. start node bằng `systemd`

Nếu dùng `cosmovisor`, node sẽ hỗ trợ quản lý nâng cấp binary tốt hơn.

### Giai đoạn 3: Chuẩn bị nơi lưu kết quả compute

Tạo thư mục job output, điển hình:

- `/var/lib/republic/jobs`

Mỗi job sẽ có thư mục riêng:

- `/var/lib/republic/jobs/<job_id>/`

Kết quả chính:

- `result.bin`

### Giai đoạn 4: Bật HTTP server

Service:

- `systemd/republic-http.service`

Khi chạy, service này mở:

- `http://localhost:8080`

để phục vụ file trong thư mục job output.

### Giai đoạn 5: Bật Cloudflare Tunnel

Service:

- `systemd/cloudflare-tunnel.service`

Script:

- `scripts/start-tunnel.sh`

Trình tự:

1. khởi chạy `cloudflared tunnel --url http://localhost:8080`
2. lấy public URL `trycloudflare.com`
3. lưu URL vào `~/tunnel-url.txt`
4. cập nhật URL đó vào `full-auto.sh`
5. restart `full-auto.sh`

Mục tiêu:

- đảm bảo mọi endpoint submit/result dùng public URL mới nhất.

### Giai đoạn 6: Chạy compute loop tự động

Script:

- `scripts/full-auto.sh`

Luồng xử lý bên trong script:

1. đọc URL tunnel hiện tại từ `~/tunnel-url.txt`
2. kiểm tra node có trả block height hay không
3. đọc nhiệt độ GPU bằng `nvidia-smi`
4. nếu GPU quá nóng thì chờ lâu hơn
5. submit một job mới lên chain bằng `republicd tx computevalidation submit-job`
6. đợi chain trả về `job_id`
7. tạo thư mục output cho job
8. chạy container `republic-llm-inference:latest` với GPU
9. sau khi có `result.bin`, tính `sha256`
10. tạo transaction `submit-job-result`
11. sửa một lỗi liên quan bech32/validator address trong file TX unsigned
12. ký transaction
13. broadcast transaction lên chain
14. ngủ theo khoảng thời gian đã tính, rồi lặp lại

Đây là vòng lặp vận hành compute end-to-end.

### Giai đoạn 7: Watchdog và giám sát

`scripts/watchdog.sh` sẽ liên tục kiểm tra:

- `full-auto.sh`
- `cloudflared`
- `http.server`

Nếu một tiến trình chết:

- script tự khởi động lại,
- nếu tunnel đổi URL thì script cập nhật lại `full-auto.sh`,
- sau đó restart `full-auto.sh`.

Song song, nhóm file trong `monitoring/` sẽ:

- thu thập trạng thái GPU,
- truy vấn trạng thái validator trên VPS,
- xuất `status.json`,
- hiển thị qua `dashboard.html`.

---

## 6. Luồng hoạt động nghiệp vụ thực tế

Có thể tóm tắt ngắn như sau:

1. `republicd` giữ node/validator online.
2. HTTP server mở thư mục chứa kết quả job.
3. Cloudflare Tunnel public HTTP server ra internet.
4. `full-auto.sh` submit job lên chain.
5. Docker container chạy inference bằng GPU.
6. Kết quả được lưu thành file trong thư mục job.
7. File đó được public qua URL tunnel.
8. `full-auto.sh` gửi transaction chứa metadata kết quả và hash lên chain.
9. Watchdog đảm bảo các process quan trọng không chết lâu.
10. Dashboard giúp operator nhìn nhanh trạng thái tổng thể.

---

## 7. Cấu trúc thư mục theo chức năng

### Thư mục gốc

- `README.md`: giới thiệu chung
- `SETUP.md`: hướng dẫn setup validator đầy đủ
- `docker-compose.yml`: mô tả cách chạy validator/gpu-miner bằng container
- `index.html`: file HTML ở gốc, có thể phục vụ mục đích hiển thị tĩnh hoặc thử nghiệm

### `scripts/`

- `install.sh`: cài nhanh dependency và binary
- `full-auto.sh`: vòng lặp compute tự động chính
- `auto_compute.sh`: script kiểm tra job pending, hiện thiên về hỗ trợ/nháp
- `watchdog.sh`: watchdog cho compute, tunnel, HTTP server
- `health_check.sh`: script kiểm tra nhanh sức khỏe hệ thống
- `start-tunnel.sh`: tạo tunnel và cập nhật URL

### `systemd/`

- `republic-http.service`: HTTP server cho thư mục job output
- `cloudflare-tunnel.service`: service chạy tunnel

### `monitoring/`

- `gpu_tracker.py`: in log tình trạng GPU
- `update_status.sh`: tổng hợp trạng thái từ WSL và VPS
- `dashboard.html`: dashboard local
- `status.json`: dữ liệu trạng thái hiện tại

### `docs/`

- tập trung vào hướng dẫn triển khai, monitoring, troubleshooting

---

## 8. Nhận xét kiến trúc

### Điểm mạnh

- Thiết kế thực dụng, tập trung vận hành thật.
- Tự động hóa được nhiều bước thủ công.
- Có cơ chế tự phục hồi bằng watchdog.
- Có phân tách tương đối rõ giữa:
  - validator node,
  - compute GPU,
  - public endpoint,
  - monitoring.

### Điểm cần lưu ý

Repo hiện có dấu hiệu là tập hợp từ nhiều giai đoạn triển khai khác nhau, nên có một số chỗ chưa hoàn toàn đồng nhất:

- `SETUP.md` dùng `~/.republicd`, nhưng `install.sh` lại tạo `~/.republic`.
- Có cả hướng triển khai bằng `systemd/native` lẫn `docker-compose`.
- Một số script đang hard-code:
  - username
  - wallet/validator address
  - VPS IP
  - path tuyệt đối như `/home/lyhaithanh/...`
- `start-tunnel.sh` và `watchdog.sh` chỉnh sửa trực tiếp nội dung `full-auto.sh`, nghĩa là cấu hình đang bị trộn vào code script thay vì tách riêng file config/env.

Điều này không làm repo “không chạy được”, nhưng cho thấy repo hiện nghiêng về **tool vận hành cá nhân hóa cho một operator cụ thể**, hơn là một sản phẩm đóng gói hoàn chỉnh cho nhiều người dùng khác nhau.

---

## 9. Kết luận

Repo `republic-ai-node` là một **bộ công cụ vận hành node + compute cho Republic AI**.

Nó bao gồm 5 lớp chính:

1. **Validator layer**: chạy `republicd`, đồng bộ chain, ký giao dịch.
2. **Compute layer**: chạy inference bằng GPU qua Docker.
3. **Result exposure layer**: dùng HTTP server + Cloudflare Tunnel để public file kết quả.
4. **Automation layer**: `full-auto.sh`, `watchdog.sh`, `start-tunnel.sh`.
5. **Monitoring layer**: health check, status updater, dashboard.

Trình tự hoạt động cốt lõi là:

1. dựng node validator,
2. bật HTTP server,
3. bật Cloudflare Tunnel,
4. chạy `full-auto.sh`,
5. script submit job, xử lý bằng GPU, public kết quả, rồi gửi kết quả lên chain,
6. watchdog và monitoring giữ hệ thống ổn định.

Nếu nhìn ở góc độ hệ thống, đây là repo phục vụ cho mô hình:

- **VPS chạy validator**
- **máy WSL2/GPU chạy compute**
- **tunnel + HTTP để public output**
- **script Bash/Python để tự động hóa toàn bộ quy trình**

---

## 10. File quan trọng nên đọc trước nếu muốn hiểu nhanh repo

Thứ tự đề xuất:

1. `README.md`
2. `SETUP.md`
3. `docs/AUTO-COMPUTE.md`
4. `scripts/full-auto.sh`
5. `scripts/start-tunnel.sh`
6. `scripts/watchdog.sh`
7. `systemd/republic-http.service`
8. `systemd/cloudflare-tunnel.service`
9. `monitoring/update_status.sh`
10. `monitoring/dashboard.html`

Chỉ cần đọc hết nhóm file trên là đã nắm được gần như toàn bộ kiến trúc và luồng vận hành của repo.
