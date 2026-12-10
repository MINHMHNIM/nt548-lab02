# NT548 – Bài thực hành 02: CI/CD cho hạ tầng AWS và ứng dụng microservices

| Câu | Nội dung | Thư mục |
| --- | --- | --- |
| 1 | Terraform + GitHub Actions + Checkov | `cau1-terraform/`, `.github/` |
| 2 | CloudFormation + CodeBuild (cfn-lint, Taskcat) + CodePipeline từ CodeCommit | `cau2-cloudformation/` |
| 3 | Jenkins + SonarQube + microservices trên Docker/Kubernetes | `cau3-microservices/` |

## Môi trường

| Thành phần | Phiên bản / giá trị |
| --- | --- |
| Tài khoản AWS | AWS Academy Learner Lab, region `us-east-1` |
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
| CKV2_AWS_11 | VPC chưa bật Flow Logs | Thêm module `flow_logs` (S3 bucket chặn public, mã hoá, versioning, lifecycle, chỉ cho HTTPS) và `aws_flow_log` trong module `vpc` |

Các check được **bỏ qua có lý do** (ghi bằng `#checkov:skip` ngay trong resource, Checkov in ra mục *Skipped* kèm lý do):

| Check | Resource | Lý do |
| --- | --- | --- |
| CKV_AWS_88 | `aws_instance.cong_khai` | Bastion bắt buộc có IP public để quản trị viên SSH vào (yêu cầu đề bài) |
| CKV_AWS_24 | `aws_vpc_security_group_ingress_rule.rieng_tu_ssh_tu_bastion` | Báo nhầm: rule dùng `referenced_security_group_id`, Checkov chỉ đọc `cidr_ipv4` nên tưởng là mở `0.0.0.0/0` |
| CKV2_AWS_5 | 2 Security Group | SG được gắn vào EC2 ở module `ec2`; Checkov không nối được tham chiếu giữa hai module |
| CKV_AWS_18 | Bucket flow log | Đây là bucket đích chứa log; bật access logging cho nó cần thêm một bucket log khác |
| CKV_AWS_144 | Bucket flow log | Bài lab chỉ dùng một region |
| CKV_AWS_145 | Bucket flow log | Đã mã hoá SSE-S3 (AES256); KMS key riêng tốn phí và Learner Lab hạn chế quyền KMS |
| CKV2_AWS_62 | Bucket flow log | Không có hệ thống nào cần nhận sự kiện khi log mới được ghi |

Kết quả Checkov hiện tại: **89 passed, 0 failed, 8 skipped**.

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
| Kiểm tra | CodeBuild | `cfn-lint` cho 6 template ứng dụng và template pipeline; `aws cloudformation package` đưa 5 nested stack lên S3; `taskcat test run` tạo stack thật trong `us-east-1`, chờ `CREATE_COMPLETE` rồi xoá |
| Triển khai | CloudFormation | Tạo hoặc cập nhật stack `nt548-lab02-cfn` từ template đã đóng gói |

Learner Lab không cho tạo IAM role, nên CodeBuild, CodePipeline, bước deploy CloudFormation và EventBridge đều dùng role có sẵn `LabRole`.

### Chạy

```powershell
cd $HOME\Documents\nt548-lab02\cau2-cloudformation
powershell -ExecutionPolicy Bypass -File scripts\kiem_tra_labrole.ps1
powershell -ExecutionPolicy Bypass -File scripts\tao_pipeline.ps1
powershell -ExecutionPolicy Bypass -File scripts\day_code_len_codecommit.ps1
```

1. `kiem_tra_labrole.ps1` kiểm tra `LabRole` có cho CodeBuild, CodePipeline, CloudFormation, EventBridge và Lambda dùng không.
2. `tao_pipeline.ps1` tạo stack `nt548-lab02-pipeline` gồm repo CodeCommit, bucket artifact, dự án CodeBuild, CodePipeline và EventBridge rule.
3. `day_code_len_codecommit.ps1` push nhánh `main` lên CodeCommit (dùng `aws codecommit credential-helper`, không cần cài thêm gì). Pipeline tự chạy sau khi push.

Theo dõi pipeline trên console **CodePipeline → nt548-lab02-pipeline**, hoặc:

```powershell
aws codepipeline get-pipeline-state --name nt548-lab02-pipeline --query "stageStates[].[stageName,latestExecution.status]" --output table
```

Một lần chạy đầy đủ mất khoảng 20–30 phút, phần lớn là taskcat tạo và xoá stack thử.

Khi pipeline xong, kiểm tra stack thật bằng 13 test case như Lab 1:

```powershell
powershell -ExecutionPolicy Bypass -File tests\kiem_tra_cfn.ps1
```

### Dọn tài nguyên

```powershell
powershell -ExecutionPolicy Bypass -File scripts\xoa_tat_ca.ps1
```

Script xoá stack hạ tầng, làm rỗng bucket artifact, xoá stack pipeline và bucket taskcat. Repo CodeCommit được giữ lại; thêm `-XoaRepo` nếu muốn xoá luôn.

### Khi gặp lỗi

| Tình huống | Cách xử lý |
| --- | --- |
| `LabRole` không cho `events.amazonaws.com` | Tạo pipeline với `-TuDongKichHoat false`, chạy pipeline bằng `aws codepipeline start-pipeline-execution --name nt548-lab02-pipeline` |
| Taskcat lỗi quyền hoặc hết thời gian | Xem log CodeBuild trong CloudWatch Logs `/codebuild/nt548-lab02-pipeline`; tạm thời có thể chạy `tao_pipeline.ps1 -ChayTaskcat false` để kiểm tra phần còn lại |
| Lambda khoá Default SG lỗi | Như Lab 1: truyền `KhoaDefaultSg=false` (TC07 sẽ trượt) |

## Câu 3: Jenkins + SonarQube + microservices

_Đang cập nhật._
