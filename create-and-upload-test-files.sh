#!/bin/bash
# create-and-upload-test-files.sh - Create 10GB of test files and upload to Azure Blob

set -e

# Configuration
TEST_DIR="/tmp/test-files"
TOTAL_SIZE_GB=10
STORAGE_ACCOUNT=""
CONTAINER_NAME=""
RESOURCE_GROUP=""
LOCATION=""

# Parse arguments
while getopts "d:s:a:c:g:h" opt; do
    case $opt in
        d) TEST_DIR="$OPTARG" ;;
        s) TOTAL_SIZE_GB="$OPTARG" ;;
        a) STORAGE_ACCOUNT="$OPTARG" ;;
        c) CONTAINER_NAME="$OPTARG" ;;
        g) RESOURCE_GROUP="$OPTARG" ;;
        h)
            echo "Usage: $0 [-d test_dir] [-s size_gb] [-a storage_account] [-c container] [-g resource_group]"
            echo "  -d  Test directory (default: /tmp/test-files)"
            echo "  -s  Total size in GB (default: 10)"
            echo "  -a  Storage account name (required if not exists)"
            echo "  -c  Container name (default: test-files)"
            echo "  -g  Resource group (default: garyRG)"
            exit 0
            ;;
        *) exit 1 ;;
    esac
done

echo "=========================================="
echo "Azure Blob Test File Generator & Uploader"
echo "=========================================="
echo ""

# Check if storage account is provided
if [ -z "$STORAGE_ACCOUNT" ]; then
    echo "Enter storage account name (or leave empty to create new): "
    read -r STORAGE_ACCOUNT
    
    if [ -z "$STORAGE_ACCOUNT" ]; then
        # Generate unique storage account name
        STORAGE_ACCOUNT="anftest$(date +%s | tail -c 7)"
        echo "Creating new storage account: $STORAGE_ACCOUNT"
    fi
fi

# Create storage account if it doesn't exist
echo "Checking storage account: $STORAGE_ACCOUNT"
if ! az storage account show -n "$STORAGE_ACCOUNT" -g "$RESOURCE_GROUP" &>/dev/null; then
    echo "Creating storage account: $STORAGE_ACCOUNT in $LOCATION"
    az storage account create \
        -n "$STORAGE_ACCOUNT" \
        -g "$RESOURCE_GROUP" \
        -l "$LOCATION" \
        --sku Standard_LRS \
        --kind StorageV2
    echo "Storage account created successfully"
else
    echo "Storage account already exists"
fi

# Get storage account key
echo "Getting storage account key..."
STORAGE_KEY=$(az storage account keys list -g "$RESOURCE_GROUP" -n "$STORAGE_ACCOUNT" --query "[0].value" -o tsv)

# Create container if it doesn't exist
echo "Creating container: $CONTAINER_NAME"
az storage container create \
    --account-name "$STORAGE_ACCOUNT" \
    --account-key "$STORAGE_KEY" \
    --name "$CONTAINER_NAME" \
    --auth-mode key 2>/dev/null || echo "Container already exists"

echo ""
echo "=========================================="
echo "Generating Test Files"
echo "=========================================="
echo ""

# Create test directory
rm -rf "$TEST_DIR"
mkdir -p "$TEST_DIR"

# Create subdirectories to simulate file share structure
mkdir -p "$TEST_DIR/documents"
mkdir -p "$TEST_DIR/images"
mkdir -p "$TEST_DIR/data"
mkdir -p "$TEST_DIR/logs"
mkdir -p "$TEST_DIR/archives"

echo "Test directory: $TEST_DIR"
echo "Target size: ${TOTAL_SIZE_GB} GB"
echo ""

# Calculate sizes (in MB)
TOTAL_SIZE_MB=$((TOTAL_SIZE_GB * 1024))
DOC_SIZE=$((TOTAL_SIZE_MB * 30 / 100))    # 30% documents
IMG_SIZE=$((TOTAL_SIZE_MB * 25 / 100))    # 25% images
DATA_SIZE=$((TOTAL_SIZE_MB * 25 / 100))   # 25% data files
LOG_SIZE=$((TOTAL_SIZE_MB * 10 / 100))    # 10% logs
ARCHIVE_SIZE=$((TOTAL_SIZE_MB * 10 / 100)) # 10% archives

START_TIME=$(date +%s)

# Function to create files
create_files() {
    local dir=$1
    local total_mb=$2
    local file_prefix=$3
    local file_ext=$4
    local min_size_mb=$5
    local max_size_mb=$6
    
    local created_mb=0
    local file_num=1
    
    while [ $created_mb -lt $total_mb ]; do
        # Random size between min and max
        local size_mb=$((min_size_mb + RANDOM % (max_size_mb - min_size_mb + 1)))
        
        # Don't exceed total
        if [ $((created_mb + size_mb)) -gt $total_mb ]; then
            size_mb=$((total_mb - created_mb))
        fi
        
        local filename="${dir}/${file_prefix}_${file_num}.${file_ext}"
        
        # Create file with random data (sparse for speed, then fill a bit for realism)
        dd if=/dev/urandom of="$filename" bs=1M count=1 status=none 2>/dev/null
        truncate -s ${size_mb}M "$filename"
        
        created_mb=$((created_mb + size_mb))
        file_num=$((file_num + 1))
        
        echo "  Created: $(basename $filename) (${size_mb} MB) - Total: ${created_mb}/${total_mb} MB"
    done
}

# Generate documents (text-like files)
echo "Creating documents (${DOC_SIZE} MB)..."
create_files "$TEST_DIR/documents" "$DOC_SIZE" "document" "txt" 1 50

# Generate images (binary files)
echo "Creating images (${IMG_SIZE} MB)..."
create_files "$TEST_DIR/images" "$IMG_SIZE" "image" "jpg" 2 20

# Generate data files
echo "Creating data files (${DATA_SIZE} MB)..."
create_files "$TEST_DIR/data" "$DATA_SIZE" "data" "dat" 10 100

# Generate logs
echo "Creating logs (${LOG_SIZE} MB)..."
create_files "$TEST_DIR/logs" "$LOG_SIZE" "log" "log" 1 10

# Generate archives
echo "Creating archives (${ARCHIVE_SIZE} MB)..."
create_files "$TEST_DIR/archives" "$ARCHIVE_SIZE" "archive" "tar" 50 200

GEN_END_TIME=$(date +%s)
GEN_DURATION=$((GEN_END_TIME - START_TIME))

echo ""
echo "File generation completed in ${GEN_DURATION} seconds"
echo ""
echo "Directory structure:"
du -h --max-depth=1 "$TEST_DIR"
echo ""
echo "Total size:"
du -sh "$TEST_DIR"
echo ""
echo "File count: $(find "$TEST_DIR" -type f | wc -l)"
echo ""

echo "=========================================="
echo "Uploading to Azure Blob Storage"
echo "=========================================="
echo ""
echo "Storage Account: $STORAGE_ACCOUNT"
echo "Container: $CONTAINER_NAME"
echo "Location: $LOCATION"
echo ""

UPLOAD_START=$(date +%s)

# Upload using azcopy for better performance (if available)
if command -v azcopy &> /dev/null; then
    echo "Using azcopy for upload..."
    
    # Get SAS token for upload
    END_DATE=$(date -u -d "2 hours" '+%Y-%m-%dT%H:%MZ')
    SAS_TOKEN=$(az storage container generate-sas \
        --account-name "$STORAGE_ACCOUNT" \
        --account-key "$STORAGE_KEY" \
        --name "$CONTAINER_NAME" \
        --permissions racwdl \
        --expiry "$END_DATE" \
        -o tsv)
    
    CONTAINER_URL="https://${STORAGE_ACCOUNT}.blob.core.windows.net/${CONTAINER_NAME}?${SAS_TOKEN}"
    
    azcopy copy "$TEST_DIR/*" "$CONTAINER_URL" --recursive=true
else
    echo "Using Azure CLI for upload (install azcopy for faster uploads)..."
    
    # Upload using Azure CLI
    az storage blob upload-batch \
        --account-name "$STORAGE_ACCOUNT" \
        --account-key "$STORAGE_KEY" \
        --destination "$CONTAINER_NAME" \
        --source "$TEST_DIR" \
        --auth-mode key \
        --no-progress
fi

UPLOAD_END=$(date +%s)
UPLOAD_DURATION=$((UPLOAD_END - UPLOAD_START))

echo ""
echo "=========================================="
echo "Upload Complete!"
echo "=========================================="
echo ""
echo "Upload duration: ${UPLOAD_DURATION} seconds"

# Calculate throughput
ACTUAL_SIZE_MB=$(du -sm "$TEST_DIR" | cut -f1)
THROUGHPUT_MBS=$((ACTUAL_SIZE_MB / UPLOAD_DURATION))

echo "Data uploaded: ${ACTUAL_SIZE_MB} MB"
echo "Average throughput: ${THROUGHPUT_MBS} MB/s"
echo ""

# Verify upload
echo "Verifying upload..."
BLOB_COUNT=$(az storage blob list \
    --account-name "$STORAGE_ACCOUNT" \
    --account-key "$STORAGE_KEY" \
    --container-name "$CONTAINER_NAME" \
    --auth-mode key \
    --query "length(@)" -o tsv)

echo "Blobs in container: $BLOB_COUNT"
echo ""

TOTAL_END=$(date +%s)
TOTAL_DURATION=$((TOTAL_END - START_TIME))

echo "=========================================="
echo "Summary"
echo "=========================================="
echo "Storage Account: $STORAGE_ACCOUNT"
echo "Container: $CONTAINER_NAME"
echo "Region: $LOCATION"
echo "Total files: $(find "$TEST_DIR" -type f | wc -l)"
echo "Total blobs: $BLOB_COUNT"
echo "Total size: ${ACTUAL_SIZE_MB} MB"
echo "Generation time: ${GEN_DURATION} seconds"
echo "Upload time: ${UPLOAD_DURATION} seconds"
echo "Total time: ${TOTAL_DURATION} seconds"
echo ""
echo "To download from ANF VM:"
echo "  azcopy copy 'https://${STORAGE_ACCOUNT}.blob.core.windows.net/${CONTAINER_NAME}/*' /mnt/anf/from-blob/ --recursive"
echo ""
echo "Cleanup test directory:"
echo "  rm -rf $TEST_DIR"
