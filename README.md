# Azure Blob to ANF Copy Workflow

This repository contains scripts for testing data transfer from Azure Blob Storage to Azure NetApp Files (ANF).

## Overview

These scripts help you:
1. Generate test files with realistic directory structure
2. Upload test files to Azure Blob Storage
3. Copy files from Blob Storage to ANF volumes

## Workflow Diagram

```mermaid
flowchart TD
    A[Start] --> B[Create Test Files<br/>create-and-upload-test-files.sh]
    B --> C{Local Test Files<br/>~10GB in /tmp/test-files}
    C --> D[Upload to Azure Blob Storage<br/>AzCopy or Azure CLI]
    D --> E{Azure Blob Storage<br/>Container: test-files}
    E --> F{Choose Copy Method}
    F -->|AzCopy| G[Copy with AzCopy<br/>Fast, Parallel Transfer]
    F -->|Azure CLI| H[Copy with Azure CLI<br/>Sequential Transfer]
    G --> I[Azure NetApp Files Volume<br/>/mnt/fromblob]
    H --> I
    I --> J[Verify Files on ANF]
    J --> K[End]
    
    style C fill:#e1f5ff
    style E fill:#fff4e1
    style I fill:#e1ffe1
    style F fill:#ffe1f5
```

## Architecture

```mermaid
graph LR
    A[Local Machine] -->|1. Generate Files| B[Test Files<br/>10GB]
    B -->|2. Upload| C[Azure Blob Storage]
    C -->|3. Copy via AzCopy/CLI| D[Azure NetApp Files]
    D -->|4. Access| E[Applications/VMs]
    
    style A fill:#f9f9f9
    style C fill:#0078d4,color:#fff
    style D fill:#008272,color:#fff
    style E fill:#f9f9f9
```

## Prerequisites

### Required Tools
- **Azure CLI**: For Azure resource management
  ```bash
  curl -sL https://aka.ms/InstallAzureCLIDeb | sudo bash
  ```

- **AzCopy** (recommended for better performance):
  ```bash
  wget -O azcopy.tar.gz https://aka.ms/downloadazcopy-v10-linux
  tar -xf azcopy.tar.gz --strip-components=1
  sudo mv azcopy /usr/local/bin/
  ```

### Azure Resources
- Azure subscription with appropriate permissions
- Resource group
- Storage account (or script will create one)
- ANF volume mounted on your Linux VM

## Scripts

### 1. create-and-upload-test-files.sh

Generates test files and uploads them to Azure Blob Storage.

#### Features
- Creates realistic file structure (documents, images, data, logs, archives)
- Generates files totaling ~10GB (configurable)
- Uploads to Azure Blob Storage using AzCopy or Azure CLI
- Creates storage account if needed

#### Usage

```bash
# Interactive mode (prompts for storage account)
./create-and-upload-test-files.sh -g <resource-group> -c <container> -l <location>

# With all parameters
./create-and-upload-test-files.sh \
  -a mystorageaccount \
  -c test-files \
  -g myResourceGroup \
  -d /tmp/test-files \
  -s 10
```

#### Parameters
| Flag | Description | Default |
|------|-------------|---------|
| `-a` | Storage account name | Auto-generated |
| `-c` | Container name | test-files |
| `-g` | Resource group | (required) |
| `-l` | Azure region | (required) |
| `-d` | Local test directory | /tmp/test-files |
| `-s` | Total size in GB | 10 |
| `-h` | Show help | - |

#### File Distribution
- **Documents** (30%): 1-50 MB text files
- **Images** (25%): 2-20 MB binary files
- **Data files** (25%): 10-100 MB data files
- **Logs** (10%): 1-10 MB log files
- **Archives** (10%): 50-200 MB archive files

### 2. copy-blob-to-anf.sh

Copies files from Azure Blob Storage to ANF volume.

#### Features
- Supports AzCopy (fast, parallel) or Azure CLI (sequential)
- Preserves directory structure
- Handles blob prefix filtering
- Automatically handles authentication

#### Usage

```bash
# Using AzCopy (recommended)
./copy-blob-to-anf.sh \
  -a mystorageaccount \
  -c test-files \
  -m /mnt/fromblob \
  -z

# Using Azure CLI
./copy-blob-to-anf.sh \
  -a mystorageaccount \
  -c test-files \
  -m /mnt/fromblob

# With blob prefix filter
./copy-blob-to-anf.sh \
  -a mystorageaccount \
  -c test-files \
  -m /mnt/fromblob \
  -p "documents/" \
  -d "docs" \
  -z
```

#### Parameters
| Flag | Description | Default |
|------|-------------|---------|
| `-a` | Storage account name | (required) |
| `-c` | Container name | (required) |
| `-m` | ANF mount point | /mnt/fromblob |
| `-p` | Blob prefix filter | (all files) |
| `-d` | Destination subdirectory | (root) |
| `-z` | Use AzCopy instead of Azure CLI | false |
| `-h` | Show help | - |

## Step-by-Step Guide

### Step 1: Mount ANF Volume

Before running the copy script, ensure your ANF volume is mounted:

```bash
# Create mount point
sudo mkdir -p /mnt/fromblob

# Mount ANF volume (example)
sudo mount -t nfs -o rw,hard,rsize=65536,wsize=65536,vers=3,tcp <anf-ip>:/<volume-path> /mnt/fromblob

# Verify mount
df -h /mnt/fromblob
```

### Step 2: Create and Upload Test Files

```bash
# Make script executable
chmod +x create-and-upload-test-files.sh

# Run the script
./create-and-upload-test-files.sh \
  -a teststorage123 \
  -c test-files \
  -g myResourceGroup \
  -l eastus \
  -s 10
```

**Expected Output:**
- Test files created in `/tmp/test-files`
- Files uploaded to blob container
- Summary with upload time and throughput

### Step 3: Copy Files to ANF

```bash
# Make script executable
chmod +x copy-blob-to-anf.sh

# Copy using AzCopy (fastest)
./copy-blob-to-anf.sh \
  -a teststorage123 \
  -c test-files \
  -m /mnt/fromblob \
  -z
```

### Step 4: Verify Files

```bash
# Check files on ANF volume
ls -lh /mnt/fromblob/

# Verify directory structure
tree -d -L 2 /mnt/fromblob/

# Check total size
du -sh /mnt/fromblob/
```

## Performance Comparison

| Method | Speed | Best For |
|--------|-------|----------|
| **AzCopy** | Fast (parallel transfers) | Large files, bulk transfers |
| **Azure CLI** | Moderate (sequential) | Small files, simple scenarios |

### Typical Performance
- **AzCopy**: 100-500 MB/s (depending on network and ANF tier)
- **Azure CLI**: 50-150 MB/s

## Troubleshooting

### Issue: ANF mount point not found
```bash
# Check if ANF is mounted
mount | grep nfs

# Verify mount point exists
ls -ld /mnt/fromblob
```

### Issue: Permission denied on ANF volume
```bash
# Check permissions
ls -la /mnt/fromblob/

# Fix permissions (if needed)
sudo chmod 777 /mnt/fromblob/
```

### Issue: AzCopy authentication fails
```bash
# Login to Azure
az login

# Verify subscription
az account show
```

### Issue: Storage account not found
```bash
# List storage accounts
az storage account list -o table

# Check resource group
az group show -n <resource-group>
```

## Cleanup

```bash
# Remove local test files
rm -rf /tmp/test-files

# Delete blob container (optional)
az storage container delete \
  --account-name teststorage123 \
  --name test-files

# Unmount ANF volume
sudo umount /mnt/fromblob
```

## Best Practices

1. **Use AzCopy for large transfers**: Significantly faster than Azure CLI
2. **Monitor ANF throughput**: Check ANF metrics during transfer
3. **Consider ANF service level**: Premium tier offers best performance
4. **Network optimization**: Ensure VM is in same region as storage and ANF
5. **Parallel transfers**: AzCopy automatically optimizes concurrency

## ANF Service Levels

| Tier | Throughput | Use Case |
|------|------------|----------|
| Standard | 16 MB/s per TB | General purpose |
| Premium | 64 MB/s per TB | High performance |
| Ultra | 128 MB/s per TB | Mission critical |

## Additional Resources

- [Azure NetApp Files Documentation](https://docs.microsoft.com/azure/azure-netapp-files/)
- [AzCopy Documentation](https://docs.microsoft.com/azure/storage/common/storage-use-azcopy-v10)
- [Azure Blob Storage Best Practices](https://docs.microsoft.com/azure/storage/blobs/storage-blobs-introduction)

## License

MIT License - Feel free to use and modify these scripts.

## Support

For issues or questions:
1. Check troubleshooting section above
2. Review Azure NetApp Files documentation
3. Check AzCopy and Azure CLI logs
