# NT548 – Bài thực hành 02: CI/CD cho hạ tầng AWS và ứng dụng microservices

| Câu | Nội dung | Thư mục |
| --- | --- | --- |
| 1 | Terraform + GitHub Actions + Checkov | `cau1-terraform/`, `.github/` |
| 2 | CloudFormation + CodeBuild (cfn-lint, Taskcat) + CodePipeline từ CodeCommit | `cau2-cloudformation/` |
| 3 | Jenkins + SonarQube + microservices trên Docker/Kubernetes | `cau3-microservices/` |

## Môi trường

| Thành phần | Phiên bản / giá trị |
| --- | --- |
| Tài khoản AWS | Câu 1 và Câu 3: AWS Academy Learner Lab; Câu 2: sandbox AWS do giảng viên cấp. Region `us-east-1` |
| Terraform | 1.17.3 (máy local và GitHub Actions) |
| AWS CLI | v2 |
| GitHub CLI | `gh` (dùng để cập nhật GitHub Secrets) |
| Hệ điều hành máy quản trị | Windows 11, PowerShell 5.1 |

Khoá AWS của Learner Lab là khoá tạm thời, đổi sau mỗi lần **Start Lab**. Learner Lab cũng không cho tạo IAM role, nên GitHub Actions không dùng được OIDC; khoá tạm thời được lưu trong GitHub Secrets và phải cập nhật lại mỗi phiên.

---

## Câu 1: Terraform + GitHub Actions + Checkov

Hạ tầng giống Bài thực hành 01 (VPC, 2 subnet, Internet Gateway, NAT Gateway, Route Tables, Security Groups, 2 máy EC2). Mỗi dịch vụ là một module trong `cau1-terraform/modules/`.

### Pipeline

```mermaid
flowchart LR
  A[push / pull request / chạy tay] --> B[kiem_tra<br/>fmt, validate, Checkov]
  B -->|PR hoặc chạy tay: plan| C[ke_hoach<br/>terraform plan]
  B -->|push main hoặc chạy tay: apply| D[trien_khai<br/>plan + apply<br/>kiểm tra sau triển khai]
  B -->|chạy tay: test| E[kiem_thu<br/>terraform test]
  F[chạy tay: destroy] --> G[huy<br/>terraform destroy]
```

| Job | Khi nào chạy | Làm gì |
| --- | --- | --- |
| `kiem_tra` | Mọi push, pull request và lần chạy tay | `terraform fmt -check`, `terraform validate`, quét Checkov; kết quả Checkov đưa lên tab **Security → Code scanning** |
| `ke_hoach` | Pull request (khi bật `TU_DONG_TRIEN_KHAI`) hoặc chạy tay `plan` | `terraform plan` với state trên S3 |
| `trien_khai` | Push lên `main` (khi bật `TU_DONG_TRIEN_KHAI`) hoặc chạy tay `apply` | `plan` + `apply`, sau đó chạy `scripts/kiem_tra_sau_trien_khai.sh` kiểm tra hạ tầng thật bằng AWS CLI |
| `kiem_thu` | Chạy tay `test` | `terraform test`: tạo tài nguyên thật, kiểm tra rồi tự xoá |
| `huy` | Chạy tay `destroy` | `terraform destroy` |

State Terraform nằm trong bucket S3 `nt548-lab02-tfstate-<account-id>`. Bucket được tạo tự động ở lần chạy đầu, bật versioning, mã hoá và chặn truy cập public. Khoá state dùng cơ chế `use_lockfile` của S3, không cần DynamoDB.

### Thay đổi so với Lab 1 sau khi quét Checkov

| Check | Vấn đề | Cách xử lý |
| --- | --- | --- |
| CKV_AWS_394 | Data source `aws_availability_zones` không cố định AZ | Bỏ data source, dùng biến `availability_zone = "us-east-1a"` |
| CKV_AWS_126 | EC2 chưa bật detailed monitoring | `monitoring = true` |
| CKV_AWS_135 | EC2 chưa bật EBS optimized | `ebs_optimized = true` |
| CKV_AWS_130 | Public subnet tự gán IP public cho mọi máy | Tắt `map_public_ip_on_launch`; chỉ bastion được gán IP public (`associate_public_ip_address = true`) |
| CKV2_AWS_11 | VPC chưa bật Flow Logs | Thêm `aws_flow_log` trong module `vpc`, ghi vào S3; module `flow_logs` cấu hình bucket: chặn public, tắt ACL, mã hoá, tự xoá log cũ, chỉ cho HTTPS |

Các check được **bỏ qua có lý do** (ghi bằng `#checkov:skip` ngay trong resource, Checkov in ra mục *Skipped* kèm lý do):

| Check | Resource | Lý do |
| --- | --- | --- |
| CKV_AWS_88 | `aws_instance.cong_khai` | Bastion bắt buộc có IP public để quản trị viên SSH vào (yêu cầu đề bài) |
| CKV_AWS_24 | `aws_vpc_security_group_ingress_rule.rieng_tu_ssh_tu_bastion` | Báo nhầm: rule dùng `referenced_security_group_id`, Checkov chỉ đọc `cidr_ipv4` nên tưởng là mở `0.0.0.0/0` |
| CKV2_AWS_5 | 2 Security Group | SG được gắn vào EC2 ở module `ec2`; Checkov không nối được tham chiếu giữa hai module |

Kết quả Checkov hiện tại: **82 passed, 0 failed, 4 skipped**.

**Giới hạn của Learner Lab với S3:** tài khoản Learner Lab có Service Control Policy cấm `s3:GetBucketObjectLockConfiguration`, mà Terraform luôn gọi quyền này khi tạo `aws_s3_bucket`. Vì vậy bucket Flow Logs (`<ten_du_an>-flow-logs-<account-id>`) được tạo trước bằng AWS CLI (`scripts/chuan_bi_bucket_flow_log.sh`, workflow tự chạy), còn Terraform chỉ cấu hình bảo mật cho bucket. Flow Logs cũng không ghi được vào CloudWatch Logs vì `LabRole` không cho dịch vụ `vpc-flow-logs.amazonaws.com` sử dụng. Job `huy` xoá luôn bucket Flow Logs sau `terraform destroy`.

### Thiết lập lần đầu

1. Tạo repo trống `nt548-lab02` trên GitHub, rồi push mã nguồn lên:

   ```powershell
   cd $HOME\Documents\nt548-lab02
   git remote add origin https://github.com/MINHMHNIM/nt548-lab02.git
   git push -u origin main
   ```

2. Cài GitHub CLI và đăng nhập (chỉ làm một lần):

   ```powershell
   winget install --id GitHub.cli
   gh auth login
   ```

3. Bấm **Start Lab**, cập nhật `~/.aws/credentials` như Lab 1, rồi đẩy khoá lên GitHub Secrets. Script tự đọc file credentials, kiểm tra khoá còn hạn, và đặt luôn `MY_IP_CIDR` theo IP hiện tại:

   ```powershell
   powershell -ExecutionPolicy Bypass -File scripts\cap_nhat_secret_aws.ps1
   ```

   Không muốn cài `gh` thì có thể nhập tay 4 secret ở **Settings → Secrets and variables → Actions**: `AWS_ACCESS_KEY_ID`, `AWS_SECRET_ACCESS_KEY`, `AWS_SESSION_TOKEN`, `MY_IP_CIDR` (dạng `x.x.x.x/32`).

4. (Tuỳ chọn) Bật tự động triển khai khi push lên `main`:

   ```powershell
   gh variable set TU_DONG_TRIEN_KHAI --body true --repo MINHMHNIM/nt548-lab02
   ```

   Khi biến này chưa bật, push chỉ chạy job `kiem_tra`, nên không bị lỗi đỏ lúc khoá AWS đã hết hạn.

### Chạy pipeline

Vào tab **Actions → Cau 1 - Terraform + Checkov → Run workflow**, chọn `hanh_dong`, hoặc chạy bằng lệnh:

```powershell
gh workflow run "Cau 1 - Terraform + Checkov" -f hanh_dong=apply --repo MINHMHNIM/nt548-lab02
gh run watch --repo MINHMHNIM/nt548-lab02
```

Thứ tự demo gợi ý: `test` → `apply` → kiểm tra SSH (bên dưới) → `destroy`.

**Luôn chạy `destroy` sau khi kiểm tra xong**, vì NAT Gateway tính phí theo giờ và vẫn chạy khi phiên Learner Lab kết thúc.

### Kiểm tra SSH từ máy quản trị (TC12, TC13)

Máy chạy GitHub Actions không nằm trong danh sách IP được SSH, nên hai test case này chạy từ máy quản trị sau khi `apply`:

```powershell
cd cau1-terraform
terraform init -backend-config="bucket=nt548-lab02-tfstate-<account-id>" -backend-config="key=cau1/terraform.tfstate" -backend-config="region=us-east-1" -backend-config="use_lockfile=true"
terraform output -raw ssh_config | Set-Content $HOME\.ssh\nt548_lab02_config -Encoding ascii
ssh -F $HOME\.ssh\nt548_lab02_config nt548-bastion "hostname"
ssh -F $HOME\.ssh\nt548_lab02_config nt548-private "curl -s https://checkip.amazonaws.com"
terraform output nat_public_ip
ssh -i $HOME\.ssh\labsuser.pem -o ConnectTimeout=5 ec2-user@<private_ip>
```

Lệnh `ssh` thứ hai phải in ra đúng `nat_public_ip` (TC12). Lệnh cuối phải timeout (TC13).

### Test case

| Mã | Dịch vụ | Nội dung | Kiểm tra bằng |
| --- | --- | --- | --- |
| TC01 | VPC | CIDR `10.0.0.0/16`, bật DNS hostnames | `terraform test`, script sau triển khai |
| TC02 | VPC | Public subnet `10.0.1.0/24`, không tự gán IP public | `terraform test`, script sau triển khai |
| TC03 | VPC | Private subnet không tự gán IP public | `terraform test`, script sau triển khai |
| TC04 | VPC | Internet Gateway gắn vào VPC | `terraform test`, script sau triển khai |
| TC05 | NAT Gateway | Available, nằm trong public subnet, có Elastic IP | `terraform test`, script sau triển khai |
| TC06 | Route Tables | Public RT → IGW, private RT → NAT, gắn đúng subnet | `terraform test`, script sau triển khai |
| TC07 | VPC | Default SG không còn rule nào | `terraform test`, script sau triển khai |
| TC08 | Security Groups | SG public chỉ có 1 rule SSH 22 từ IP /32; chặn `0.0.0.0/0` | `terraform test`, script sau triển khai |
| TC09 | Security Groups | SG private chỉ nhận SSH 22 từ SG public | `terraform test`, script sau triển khai |
| TC10 | EC2 | Bastion ở public subnet, có IP public, IMDSv2, detailed monitoring | `terraform test`, script sau triển khai, SSH |
| TC11 | EC2 | Máy private không có IP public, vào được qua bastion | `terraform test`, script sau triển khai, SSH |
| TC12 | NAT Gateway | Máy private ra Internet bằng IP của NAT | SSH + `curl` |
| TC13 | Security Groups | SSH thẳng vào máy private bị chặn | SSH |
| TC14 | VPC Flow Logs | Flow log ACTIVE, ghi mọi luồng vào bucket S3 an toàn | `terraform test`, script sau triển khai |

### Chạy trên máy local

```powershell
cd cau1-terraform
terraform fmt -recursive
terraform init -backend=false
terraform validate
pip install checkov
checkov -d . --framework terraform
```

---

## Câu 2: CloudFormation + CodeBuild + CodePipeline

Hạ tầng giống Bài thực hành 01, viết bằng CloudFormation: stack gốc `templates/main.yaml` gọi 5 nested stack trong `templates/modules/`. Pipeline được dựng bằng chính CloudFormation (`pipeline/pipeline.yaml`).

> **Tài khoản chạy câu này:** Learner Lab chặn cả CodeBuild lẫn CodePipeline. `codebuild:CreateProject` bị policy `Pvoclabs2` cấm thẳng (explicit deny), CodePipeline không được phép assume `LabRole`, tạo IAM role mới cũng bị từ chối. Vì vậy Câu 2 được chạy trên **sandbox AWS do giảng viên cấp** (user `cloud_user`, region `us-east-1`, dữ liệu tự xoá sau 4 giờ). Sandbox này cho tạo IAM role và dùng CodeCommit, CodeBuild, CodePipeline. Kết quả: pipeline xanh cả 3 bước, 13/13 test case đạt.
>
> Hai script dùng để kiểm chứng quyền của từng tài khoản: `scripts\cau2_chung_minh_learner_lab.ps1` (Learner Lab: cả 4 việc bị chặn) và `scripts\kiem_tra_sandbox.ps1` (sandbox: tạo được IAM role, repo CodeCommit, dự án CodeBuild và CodePipeline; thử xong tự xoá).

### Pipeline

```mermaid
flowchart LR
  A[git push lên CodeCommit] --> B[EventBridge rule]
  B --> C[Nguon<br/>CodeCommit]
  C --> D[KiemTra<br/>CodeBuild]
  D --> E[TrienKhai<br/>CloudFormation CREATE_UPDATE]
  subgraph D1[CodeBuild - buildspec.yml]
    direction TB
    L[cfn-lint] --> P[aws cloudformation package] --> T[taskcat test run<br/>tạo stack thật rồi xoá]
  end
  D -.-> D1
```

| Bước | Dịch vụ | Làm gì |
| --- | --- | --- |
| Nguồn | CodeCommit | Lấy mã nguồn nhánh `main` của repo `nt548-lab02` |
| Kích hoạt | EventBridge | Rule bắt sự kiện commit mới trên `main` và chạy pipeline |
| Kiểm tra | CodeBuild | `cfn-lint` cho 6 template hạ tầng và template pipeline; `aws cloudformation package` đưa 5 nested stack lên S3; `taskcat test run` tạo stack thật trong `us-east-1`, chờ `CREATE_COMPLETE` rồi xoá |
| Triển khai | CloudFormation | Tạo hoặc cập nhật stack `nt548-lab02-cfn` từ template đã đóng gói |

Stack pipeline tự tạo 5 IAM role, mỗi role chỉ dùng cho một việc:

| Role | Dùng cho | Quyền |
| --- | --- | --- |
| `RoleCodePipeline` | CodePipeline | Đọc/ghi bucket artifact, lấy mã từ repo, chạy dự án CodeBuild, tạo/cập nhật stack `nt548-lab02-cfn`, chuyển `RoleCloudFormation` cho bước deploy |
| `RoleCodeBuild` | CodeBuild (cfn-lint, package, taskcat) | `PowerUserAccess` (taskcat phải tạo VPC, NAT, EC2, Lambda thật) và chuyển role Lambda |
| `RoleCloudFormation` | Bước TrienKhai | `PowerUserAccess`, chuyển role Lambda và chuyển chính nó (nested stack dùng chung role deploy) |
| `RoleLambdaKhoaSg` | Lambda custom resource khoá Default SG | Ghi log, đọc rule và gỡ rule của Security Group |
| `RoleEventBridge` | Rule EventBridge | Chỉ được chạy đúng pipeline này |

### Chạy

1. Đăng nhập console sandbox, tạo access key cho `cloud_user` (**IAM → Users → cloud_user → Security credentials → Create access key → Command Line Interface**). Cấu hình vào một profile riêng để không đè khoá Learner Lab:

   ```powershell
   aws configure --profile sandbox
   $env:AWS_PROFILE = "sandbox"
   ```

   Nhập region `us-east-1`. Các lệnh bên dưới chạy trong cùng cửa sổ PowerShell này.

2. Tạo pipeline và đẩy mã nguồn lên CodeCommit:

   ```powershell
   cd $HOME\Documents\nt548-lab02\cau2-cloudformation
   powershell -ExecutionPolicy Bypass -File scripts\tao_pipeline.ps1
   powershell -ExecutionPolicy Bypass -File scripts\day_code_len_codecommit.ps1
   ```

   - `tao_pipeline.ps1` tạo key pair `nt548-lab02` nếu chưa có (khoá lưu ở `~\.ssh\nt548-lab02.pem`), rồi tạo stack `nt548-lab02-pipeline` gồm repo CodeCommit, bucket artifact, 5 IAM role, dự án CodeBuild, CodePipeline và EventBridge rule.
   - `day_code_len_codecommit.ps1` push nhánh `main` lên CodeCommit (dùng `aws codecommit credential-helper`, không cần cài thêm gì). EventBridge tự chạy pipeline sau khi push.
   - Ngay khi được tạo, CodePipeline tự chạy thử một lần và lần này lỗi ở bước Nguon vì repo còn trống. Đó là bình thường; lần chạy do push mới là lần cần xem.

   Nếu tài khoản không có CodeCommit, dùng nguồn S3: `tao_pipeline.ps1 -LoaiNguon S3`, rồi `scripts\day_code_len_s3.ps1` (nén commit hiện tại thành zip và đưa lên bucket artifact; EventBridge bắt sự kiện file mới và chạy pipeline).

3. Theo dõi trên console **CodePipeline → nt548-lab02-pipeline**, hoặc:

   ```powershell
   aws codepipeline get-pipeline-state --name nt548-lab02-pipeline --query "stageStates[].[stageName,latestExecution.status]" --output table
   ```

   Thời gian thực tế trên sandbox: bước KiemTra khoảng 10 phút (taskcat chiếm khoảng 9 phút), bước TrienKhai khoảng 5 phút.

4. Kiểm tra stack thật bằng 13 test case như Lab 1:

   ```powershell
   powershell -ExecutionPolicy Bypass -File tests\kiem_tra_cfn.ps1 -KhoaSsh $HOME\.ssh\nt548-lab02.pem
   ```

### Dọn tài nguyên

```powershell
powershell -ExecutionPolicy Bypass -File scripts\xoa_tat_ca.ps1
```

Script xoá stack hạ tầng, làm rỗng bucket artifact, xoá stack pipeline và bucket taskcat. Repo CodeCommit được giữ lại; thêm `-XoaRepo` nếu muốn xoá luôn. Sandbox tự xoá mọi thứ sau 4 giờ, nhưng vẫn nên dọn ngay khi xong.

### Khi gặp lỗi

| Tình huống | Cách xử lý |
| --- | --- |
| TrienKhai báo `Stack ... ROLLBACK_COMPLETE` hoặc `non-updatable status` | Lần deploy trước lỗi để lại stack rỗng; chế độ `CREATE_UPDATE` không tự xoá stack hỏng. Chạy `aws cloudformation delete-stack --stack-name nt548-lab02-cfn` rồi `aws cloudformation wait stack-delete-complete --stack-name nt548-lab02-cfn`, sau đó bấm **Retry** ở bước TrienKhai |
| `Provided region_name 'us-east-1.' doesn't match` | Gõ thừa ký tự khi `aws configure`: chạy `aws configure set region us-east-1 --profile sandbox` |
| Taskcat lỗi quyền hoặc hết thời gian | Xem log CodeBuild trong CloudWatch Logs `/codebuild/nt548-lab02-pipeline`; tạm thời có thể chạy `tao_pipeline.ps1 -ChayTaskcat false` để kiểm tra phần còn lại |
| Lambda khoá Default SG lỗi | Như Lab 1: truyền `KhoaDefaultSg=false` (TC07 sẽ trượt) |
| Chạy trên Learner Lab | Không chạy được (xem ghi chú đầu mục). `scripts\kiem_tra_labrole.ps1` cho thấy `LabRole` không tin cậy CodeBuild và CodePipeline |

## Câu 3: Jenkins + SonarQube + microservices

### Ứng dụng

Một cửa hàng nhỏ gồm 3 microservices, mỗi dịch vụ là một image Docker riêng:

| Dịch vụ | Công nghệ | Vai trò |
| --- | --- | --- |
| `san-pham` | Python 3.12, FastAPI | Danh sách sản phẩm, tồn kho |
| `don-hang` | Python 3.12, FastAPI | Tạo đơn hàng; gọi `san-pham` để kiểm tra sản phẩm, tồn kho và tính tiền |
| `cong-vao` | nginx trên Alpine 3.24, chạy bằng user 10001 | Cổng vào duy nhất: phục vụ trang web và chuyển `/san-pham`, `/don-hang` tới dịch vụ tương ứng |

Unit test: 6 test cho `san-pham`, 7 test cho `don-hang`, độ phủ 100%.

### Hạ tầng

Một máy EC2 `t3.large` (Ubuntu 24.04) trong Learner Lab, tạo bằng Terraform (`ha-tang/`). Script `ha-tang/cai_dat.sh` chạy tự động khi máy khởi động lần đầu:

| Thành phần | Chạy ở đâu | Cổng |
| --- | --- | --- |
| Jenkins (cấu hình bằng JCasC, job tạo sẵn) | Docker, mạng host | 8080 |
| SonarQube Community Build | Docker | 9000 |
| Docker registry nội bộ | Docker, chỉ nghe `127.0.0.1` | 5000 |
| Kubernetes (k3s, 1 node) | systemd | 6443 (nội bộ) |
| Ứng dụng (NodePort) | k3s | 30080 |

Security Group chỉ mở 22, 8080, 9000, 30080 cho IP của quản trị viên.

### Pipeline Jenkins

```mermaid
flowchart LR
  A[push GitHub] -->|poll 2 phút| B[Chuan bi]
  B --> C[Unit test<br/>song song 2 dịch vụ]
  C --> D[SonarQube<br/>+ Quality Gate]
  D --> E[Build 3 image]
  E --> F[Trivy<br/>image + mã nguồn]
  F --> G[Push registry]
  G --> H[Deploy k3s<br/>rollout status]
  H --> I[Kiểm thử sau<br/>triển khai]
```

| Stage | Làm gì | Dừng pipeline khi |
| --- | --- | --- |
| Unit test | `pytest` trong container `python:3.12-slim`, xuất JUnit và coverage | Có test trượt |
| SonarQube + Quality Gate | `sonar-scanner` gửi mã nguồn và coverage lên SonarQube, chờ Quality Gate | Quality Gate đỏ |
| Build Docker image | Build `san-pham`, `don-hang`, `cong-vao`, tag `<số build>-<commit>` | Build lỗi |
| Trivy | Quét lỗ hổng 3 image; quét thư viện Python, secret, Dockerfile và manifest Kubernetes | Image có lỗ hổng CRITICAL đã có bản vá; mã nguồn có lỗi HIGH/CRITICAL |
| Deploy | `kubectl apply` với tag mới, chờ `rollout status` | Pod không lên trong 3 phút |
| Kiểm thử sau triển khai | Gọi 7 API qua NodePort 30080 | Mã HTTP sai |

Báo cáo Trivy được lưu thành artifact của mỗi lần build.

### Bảo mật

- Container chạy non-root (UID 10001), root filesystem chỉ đọc, bỏ hết Linux capabilities, không cho leo quyền.
- Namespace `nt548` bật Pod Security Standard mức `restricted`.
- NetworkPolicy chặn mặc định; chỉ `cong-vao` nhận kết nối từ ngoài, `san-pham` chỉ nhận từ `cong-vao` và `don-hang`, `don-hang` chỉ nhận từ `cong-vao`.
- Mật khẩu Jenkins, SonarQube và token được sinh ngẫu nhiên khi cài đặt, lưu trong `/etc/nt548/thong-tin.txt` (chỉ root đọc được), không có trong mã nguồn.
- Checkov quét manifest Kubernetes, Dockerfile và Terraform đều không lỗi.

### Chạy

Repo phải ở chế độ **public** trên GitHub để Jenkins tải mã nguồn mà không cần khoá.

```powershell
cd $HOME\Documents\nt548-lab02\cau3-microservices\ha-tang
$ip = (curl.exe -s https://checkip.amazonaws.com).Trim()
"my_ip_cidr = `"$ip/32`"" | Set-Content terraform.tfvars -Encoding ascii
terraform init
terraform apply
```

Máy cần khoảng 10–15 phút để cài Docker, k3s, SonarQube và Jenkins. Theo dõi và lấy tài khoản:

```powershell
ssh -i $HOME\.ssh\labsuser.pem ubuntu@<public_ip> "sudo tail -n 30 /var/log/nt548-cai-dat.log"
ssh -i $HOME\.ssh\labsuser.pem ubuntu@<public_ip> "sudo cat /etc/nt548/thong-tin.txt"
```

Sau đó:

1. Mở Jenkins (`terraform output jenkins_url`), đăng nhập `admin`. Job `nt548-microservices` đã có sẵn và tự chạy lần đầu trong vòng 2 phút.
2. Mở SonarQube (`terraform output sonarqube_url`) để xem kết quả phân tích dự án `nt548-microservices`.
3. Mở ứng dụng (`terraform output ung_dung_url`), chọn số lượng rồi bấm **Đặt hàng** để tạo đơn hàng.
4. Demo CI/CD: sửa mã (ví dụ thêm sản phẩm trong `services/san-pham/app/main.py` kèm test), push lên GitHub; Jenkins tự chạy và triển khai bản mới.

Khi Learner Lab hết phiên, máy EC2 dừng; lần Start Lab sau máy chạy lại, mọi dịch vụ tự khởi động nhưng **IP public đổi**. Chạy `terraform apply -refresh-only` để xem IP mới. Nếu IP nhà bạn đổi, chạy lại `terraform apply` với IP mới.

### Dọn tài nguyên

```powershell
terraform destroy
```

### Chạy thử trên máy local

```powershell
cd cau3-microservices\services\san-pham
pip install -r requirements.txt -r requirements-test.txt
pytest
```

Nếu có Docker Desktop: `docker compose up --build` trong `cau3-microservices`, rồi mở `http://localhost:8088`.
