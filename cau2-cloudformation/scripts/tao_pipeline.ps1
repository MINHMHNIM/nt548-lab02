param(
    [string]$TenStack = "nt548-lab02-pipeline",
    [string]$Region = "us-east-1",
    [string]$ChayTaskcat = "true",
    [string]$TuDongKichHoat = "true"
)

$goc = Split-Path -Parent $PSScriptRoot

aws sts get-caller-identity --query Arn --output text | Out-Null
if ($LASTEXITCODE -ne 0) {
    Write-Host "Khoa AWS het han hoac chua cau hinh. Cap nhat lai file ~/.aws/credentials." -ForegroundColor Red
    exit 1
}

$ip = (curl.exe -s https://checkip.amazonaws.com).Trim()
Write-Host "IP duoc phep SSH vao bastion: $ip/32"

Write-Host "Tao/cap nhat stack $TenStack (CodeCommit, S3, CodeBuild, CodePipeline, EventBridge)..."
aws cloudformation deploy `
    --template-file (Join-Path $goc "pipeline\pipeline.yaml") `
    --stack-name $TenStack `
    --parameter-overrides "MyIpCidr=$ip/32" "ChayTaskcat=$ChayTaskcat" "TuDongKichHoat=$TuDongKichHoat" `
    --region $Region
if ($LASTEXITCODE -ne 0) {
    Write-Host "Tao pipeline that bai. Cac buoc bi loi:" -ForegroundColor Red
    aws cloudformation describe-stack-events --stack-name $TenStack --region $Region `
        --query "StackEvents[?contains(ResourceStatus,'FAILED')].[LogicalResourceId,ResourceStatusReason]" --output table
    exit 1
}

aws cloudformation describe-stacks --stack-name $TenStack --region $Region `
    --query "Stacks[0].Outputs[].[OutputKey,OutputValue]" --output table
Write-Host "Buoc tiep theo: chay scripts\day_code_len_codecommit.ps1 de day ma nguon len CodeCommit va kich hoat pipeline." -ForegroundColor Green
