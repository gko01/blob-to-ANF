#!/bin/bash
# Copy files from Azure Blob Storage to Azure NetApp Files Volume (Linux/WSL)

set -e

# Default values
ANF_MOUNT_POINT="/mnt/fromblob"
BLOB_PREFIX=""
DESTINATION_PATH=""
USE_AZCOPY=false

# Display usage
usage() {
    echo "Usage: $0 -a <storage-account> -c <container> [-m <mount-point>] [-p <blob-prefix>] [-d <destination>] [-z]"
    echo ""
    echo "Required:"
    echo "  -a    Storage account name"
    echo "  -c    Container name"
    echo ""
    echo "Optional:"
    echo "  -m    ANF mount point (default: /mnt/fromblob, can be any mountpoint)"
    echo "  -p    Blob prefix filter"
    echo "  -d    Destination subdirectory in ANF volume"
    echo "  -z    Use AzCopy instead of Azure CLI"
    echo "  -h    Show this help message"
    exit 1
}

# Parse arguments
while getopts "a:c:m:p:d:zh" opt; do
    case $opt in
        a) STORAGE_ACCOUNT="$OPTARG" ;;
        c) CONTAINER_NAME="$OPTARG" ;;
        m) ANF_MOUNT_POINT="$OPTARG" ;;
        p) BLOB_PREFIX="$OPTARG" ;;
        d) DESTINATION_PATH="$OPTARG" ;;
        z) USE_AZCOPY=true ;;
        h) usage ;;
        *) usage ;;
    esac
done

# Validate required parameters
if [ -z "$STORAGE_ACCOUNT" ] || [ -z "$CONTAINER_NAME" ]; then
    echo "ERROR: Storage account and container name are required"
    usage
fi

echo "========================================"
echo "Blob to ANF Copy Script (Linux)"
echo "========================================"

# Validate ANF mount point exists
if [ ! -d "$ANF_MOUNT_POINT" ]; then
    echo "ERROR: ANF mount point does not exist: $ANF_MOUNT_POINT"
    echo "Please mount your ANF volume first or provide the correct mount point."
    exit 1
fi

# Set destination directory
if [ -n "$DESTINATION_PATH" ]; then
    DESTINATION_DIR="$ANF_MOUNT_POINT/$DESTINATION_PATH"
else
    DESTINATION_DIR="$ANF_MOUNT_POINT"
fi

# Create destination directory if it doesn't exist
mkdir -p "$DESTINATION_DIR"

echo ""
echo "Configuration:"
echo "  Storage Account:  $STORAGE_ACCOUNT"
echo "  Container:        $CONTAINER_NAME"
echo "  Blob Prefix:      ${BLOB_PREFIX:-(all files)}"
echo "  Destination:      $DESTINATION_DIR"
echo "  Using AzCopy:     $USE_AZCOPY"
echo ""

# Method 1: Using AzCopy (Recommended)
if [ "$USE_AZCOPY" = true ]; then
    echo "Using AzCopy for file transfer..."
    
    # Check if azcopy is installed
    if ! command -v azcopy &> /dev/null; then
        echo "ERROR: AzCopy is not installed."
        echo "Install with: wget -O azcopy.tar.gz https://aka.ms/downloadazcopy-v10-linux && tar -xf azcopy.tar.gz --strip-components=1"
        exit 1
    fi
    
    # Get storage account key to avoid Azure AD authentication loop
    echo "Retrieving storage account key..."
    STORAGE_KEY=$(az storage account keys list --account-name "$STORAGE_ACCOUNT" --query "[0].value" -o tsv)
    
    if [ -z "$STORAGE_KEY" ]; then
        echo "ERROR: Could not retrieve storage account key"
        echo "Falling back to Azure AD authentication..."
        SOURCE_URL="https://${STORAGE_ACCOUNT}.blob.core.windows.net/${CONTAINER_NAME}"
    else
        # Build source URL with SAS token
        echo "Generating SAS token..."
        EXPIRY=$(date -u -d "1 hour" '+%Y-%m-%dT%H:%MZ')
        SAS_TOKEN=$(az storage container generate-sas \
            --account-name "$STORAGE_ACCOUNT" \
            --account-key "$STORAGE_KEY" \
            --name "$CONTAINER_NAME" \
            --permissions rl \
            --expiry "$EXPIRY" \
            -o tsv)
        
        SOURCE_URL="https://${STORAGE_ACCOUNT}.blob.core.windows.net/${CONTAINER_NAME}?${SAS_TOKEN}"
    fi
    
    if [ -n "$BLOB_PREFIX" ]; then
        # For SAS token URLs, insert prefix before the ?
        if [[ "$SOURCE_URL" == *"?"* ]]; then
            BASE_URL="${SOURCE_URL%%\?*}"
            SAS_PART="${SOURCE_URL#*\?}"
            SOURCE_URL="${BASE_URL}/${BLOB_PREFIX}?${SAS_PART}"
        else
            SOURCE_URL="${SOURCE_URL}/${BLOB_PREFIX}"
        fi
    fi
    
    # Copy files
    echo ""
    echo "Starting copy operation..."
    azcopy copy "$SOURCE_URL" "$DESTINATION_DIR" --recursive=true --check-length=false
    
# Method 2: Using Azure CLI
else
    echo "Using Azure CLI for file transfer..."
    
    # Check if Azure CLI is installed
    if ! command -v az &> /dev/null; then
        echo "ERROR: Azure CLI is not installed."
        echo "Install with: curl -sL https://aka.ms/InstallAzureCLIDeb | sudo bash"
        exit 1
    fi
    
    # Get storage account key
    echo "Retrieving storage account key..."
    STORAGE_KEY=$(az storage account keys list --account-name "$STORAGE_ACCOUNT" --query "[0].value" -o tsv)
    
    if [ -z "$STORAGE_KEY" ]; then
        echo "ERROR: Could not retrieve storage account key"
        exit 1
    fi
    
    # List all blobs in container
    echo "Listing blobs..."
    BLOB_LIST=$(az storage blob list \
        --account-name "$STORAGE_ACCOUNT" \
        --account-key "$STORAGE_KEY" \
        --container-name "$CONTAINER_NAME" \
        --prefix "$BLOB_PREFIX" \
        --query "[].name" -o tsv)
    
    TOTAL_BLOBS=$(echo "$BLOB_LIST" | wc -l)
    echo "Found $TOTAL_BLOBS blob(s) to copy"
    echo ""
    
    if [ -z "$BLOB_LIST" ]; then
        echo "No blobs found matching the criteria. Exiting."
        exit 0
    fi
    
    # Copy each blob
    CURRENT_BLOB=0
    while IFS= read -r BLOB_NAME; do
        [ -z "$BLOB_NAME" ] && continue
        
        CURRENT_BLOB=$((CURRENT_BLOB + 1))
        RELATIVE_PATH="$BLOB_NAME"
        
        # Remove prefix if specified
        if [ -n "$BLOB_PREFIX" ]; then
            RELATIVE_PATH="${BLOB_NAME#$BLOB_PREFIX}"
            RELATIVE_PATH="${RELATIVE_PATH#/}"
        fi
        
        DESTINATION_FILE="$DESTINATION_DIR/$RELATIVE_PATH"
        DESTINATION_FILE_DIR=$(dirname "$DESTINATION_FILE")
        
        echo "[$CURRENT_BLOB/$TOTAL_BLOBS] Copying: $BLOB_NAME"
        
        # Create directory structure if needed
        mkdir -p "$DESTINATION_FILE_DIR"
        
        # Download blob
        if az storage blob download \
            --account-name "$STORAGE_ACCOUNT" \
            --account-key "$STORAGE_KEY" \
            --container-name "$CONTAINER_NAME" \
            --name "$BLOB_NAME" \
            --file "$DESTINATION_FILE" \
            --output none 2>/dev/null; then
            echo "  -> Copied to: $DESTINATION_FILE"
        else
            echo "  -> ERROR: Failed to copy blob"
        fi
    done <<< "$BLOB_LIST"
fi

echo ""
echo "========================================"
echo "Copy operation completed!"
echo "========================================"
echo ""
echo "Files are now available on ANF volume at: $DESTINATION_DIR"
