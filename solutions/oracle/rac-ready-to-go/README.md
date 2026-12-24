<!-- Update this title with a descriptive name. Use sentence case. -->
# PowerVS Automation for Oracle Real Application Clusters (RAC) Database - One Click

<!--
Update status and "latest release" badges:
  1. For the status options, see https://terraform-ibm-modules.github.io/documentation/#/badge-status
  2. Update the "latest release" badge to point to the correct module's repo. Replace "terraform-ibm-module-template" in two places.
-->
[![Graduated (Supported)](https://img.shields.io/badge/status-Graduated%20(Supported)-brightgreen?style=plastic)](https://terraform-ibm-modules.github.io/documentation/#/badge-status)
[![latest release](https://img.shields.io/github/v/release/terraform-ibm-modules/terraform-ibm-powervs-oracle?logo=GitHub&sort=semver)](https://github.com/terraform-ibm-modules/terraform-ibm-powervs-oracle/releases/latest)
[![pre-commit](https://img.shields.io/badge/pre--commit-enabled-brightgreen?logo=pre-commit&logoColor=white)](https://github.com/pre-commit/pre-commit)
[![Renovate enabled](https://img.shields.io/badge/renovate-enabled-brightgreen.svg)](https://renovatebot.com/)
[![semantic-release](https://img.shields.io/badge/%20%20%F0%9F%93%A6%F0%9F%9A%80-semantic--release-e10079.svg)](https://github.com/semantic-release/semantic-release)

<!--
Add a description of modules in this repo.
Expand on the repo short description in the .github/settings.yml file.

For information, see "Module names and descriptions" at
https://terraform-ibm-modules.github.io/documentation/#/implementation-guidelines?id=module-names-and-descriptions
-->

This module offers fully automated solution for deploying Oracle Real Application Clusters (RAC) 19c Database on IBM PowerVS AIX Virtual Server Instances (VSI).
## Overview

This fully automated deployable architecture creates a complete Oracle RAC 19c environment (2 nodes) on IBM Power Virtual Server (PowerVS) with integrated PowerVS VPC landing zone infrastructure. It eliminates the need for pre-existing PowerVS workspaces and manual configuration scripts.

## Reference Architecture

<img width="450" alt="image" src="https://github.com/nava-dba/terraform-ibm-oracle-powervs-da/blob/main/images/Oracle_DA_RAC_FA.svg" />

This solution deploys:

#### VPC Landing Zone Infrastructure
- **Management VSI (Bastion Host)**: Secure SSH access point with floating IP
- **Network Services VSI**: Hosts SQUID proxy, DNS forwarder, NTP server, NFS server, and Ansible execution node
- **Transit Gateway**: Connects VPC to PowerVS workspace
- **VPC Networking**: Subnets, security groups, and network ACLs
- **Optional Components**: Client-to-site VPN, IBM Cloud Monitoring, Security and Compliance Center Workload Protection

For more details refer to IBM Cloud docs [Power Virtual Server with VPC landing zone](https://cloud.ibm.com/docs/powervs-vpc?topic=powervs-vpc-automation-solution-overview)

#### PowerVS Infrastructure
- **PowerVS Workspace**: Automatically created in specified zone
- **Management Network**: Private network for Ansible and administrative access. The CIDR is configurable with `powervs_management_network_cidr` (default `10.51.0.0/24`).
- **Oracle RAC Networks**: Requires 3 networks. One Oracle RAC public network (client, node VIPs and SCAN) and two Oracle RAC private interconnect networks (cluster heartbeat, MTU 9000). The CIDRs are configurable with `rac_public_cidr`, `rac_private1_cidr` and `rac_private2_cidr` (defaults `172.16.10.0/24`, `10.60.30.0/28` and `10.50.20.0/28`). The last IP range of the Oracle RAC public network (`.241` - `.254`) is reserved for the SCAN and node VIPs. See [Network planning](#network-planning).
- **AIX VSIs**: 2 RAC nodes with four network interfaces each (`en0` management, `en1` Oracle RAC public, `en2` and `en3` Oracle RAC private)
- **Storage**:
  - Node-local volumes: `rootvg`, `oravg` (Oracle binaries) and `arch` (archive logs)
  - Shared volumes (attached to all nodes): `CRSDG`, `GIMR`, `DATA` and `REDO` for Oracle ASM

#### Automated Configuration
- Network services (proxy, DNS, NTP, NFS) configured via Ansible
- A DNS zone for the cluster domain with node, node VIP and SCAN records is added to the DNS server on the Network Services VSI
- The File Storage NFS share is mounted on every AIX node
- Oracle binaries downloaded from IBM Cloud Object Storage
- Oracle Grid Infrastructure and Oracle Database 19c RAC software installation
- RAC database creation with specified SID

## Key Features

✅ **Fully Automated**: No manual steps required after deployment
✅ **Production Ready**: Based on IBM's standard-plus-vsi reference architecture
✅ **No Pre-requisites**: Creates all infrastructure from scratch
✅ **Oracle ASM**: Shared ASM disk groups (CRSDG, GIMR, DATA, REDO) across all RAC nodes
✅ **Secure**: Built-in VPN support, security groups, and compliance options
✅ **Scalable**: Configurable number of RAC nodes, compute and storage resources

## Prerequisites

### Required
1. **IBM Cloud Account** with appropriate permissions
2. **IBM Cloud API Key** with Editor role or higher. Refer to the [API Keys](https://www.ibm.com/docs/en/masv-and-l/cd?topic=cli-creating-your-cloud-api-key) for detailed description.
3. **SSH Key Pair** (RSA format)
4. **Oracle Binaries** uploaded to IBM Cloud Object Storage:
   - Oracle Database 19c installation files
   - Oracle Grid Infrastructure 19c (mandatory for RAC, as ASM is required)
   - Latest Release Update (RU) patch
   - Latest OPatch utility
   - Oracle Cluster Verification Utility (cluvfy) for AIX
5. **IBM Cloud Object Storage Service Credentials** (JSON format). Please refer to [COS Service Credentials](https://cloud.ibm.com/docs/cloud-object-storage?topic=cloud-object-storage-service-credentials)
6. **ARP broadcast enabled on the PowerVS workspace** (raise an IBM Support ticket). It is required for the RAC node VIP and SCAN failover.
7. **AIX image** available in the PowerVS workspace (`pi_aix_image_name`)

### Permissions Required
- PowerVS workspace creation
- VPC infrastructure creation
- Transit Gateway creation
- Resource group access
- Object Storage access

For information about configuring permissions, contact your account administrator. For more details refer to [IAM in IBM Cloud](https://cloud.ibm.com/docs/account?topic=account-cloudaccess).

## Network planning

This solution creates four PowerVS networks and four VPC subnets. All of them must use unique, non-overlapping CIDRs. The deployment fails at plan time with a list of the overlapping networks if two of them collide.

| Network | Terraform Input Variable | Default | Requirements |
|---|---|---|---|
| PowerVS management | `powervs_management_network_cidr` | 10.51.0.0/24 | Private network used by Ansible and administrative access |
| RAC public | `rac_public_cidr` | 172.16.10.0/24 | Prefix length `/24` or larger. Instance IPs use `.2` - `.240`, the SCAN uses `.241` - `.243` and the node VIPs start at `.245` |
| RAC private 1 | `rac_private1_cidr` | 10.60.30.0/28 | Prefix length `/28` or larger |
| RAC private 2 | `rac_private2_cidr` | 10.50.20.0/28 | Prefix length `/28` or larger |
| VPC subnets | `vpc_subnet_cidrs` | 10.10.10.0/24, 10.20.10.0/24, 10.30.10.0/24, 10.40.10.0/24 | New IP pools (VPN, management, VPE and edge) |
| VPN client pool | `client_to_site_vpn.client_ip_pool` | 192.168.0.0/16 | Checked only when the VPN is enabled |

Each RAC network CIDR must be a valid private (RFC 1918) IPv4 network address, for example `172.16.10.0/24` and not `172.16.10.5/24`. Also make sure that none of the CIDRs overlap with your on-premises networks, existing VPCs or other PowerVS networks reachable through the Transit Gateway.

## Quick Start

### 1. Prepare Oracle Binaries

a) Create the COS bucket and upload oracle binaries.
   Please refer to [Getting started with Cloud Object Storage](https://cloud.ibm.com/docs/cloud-object-storage?topic=cloud-object-storage-getting-started-cloud-object-storage)

b) Download Oracle Binaries from [Oracle Site](https://edelivery.oracle.com/osdc/faces/SoftwareDelivery) and Release Update(RU) system patches 19.X from [Oracle MOS](https://support.oracle.com).
   - RDBMS Base software: V982583-01_193000_db.zip
   - Grid Infrastructure software: V982588-01_193000_grid.zip
   - Download the latest System Patch (Release Update) 19.X containing both grid and rdbms RU patches for AIX from My Oracle Support. Refer to this MOS note [2521164.1](https://support.oracle.com/epmos/faces/DocumentDisplay?parent=DOCUMENT&sourceId=2521164.1&id=2521164.1) and also refer to this [Oracle documentation](https://docs.oracle.com/en/database/oracle/oracle-database/19/ntdbi/downloading-and-installing-patch-updates.html) to understand more on Oracle patch updates.
   - OPatch utility: p6880880_190000_AIX64-5L.zip
   - Cluster Verification Utility: cvupack_aix_7_ppc64.zip

c) Upload the Oracle binaries to IBM Cloud COS bucket. Please refer to this documentation to upload the files.
[Upload data to COS Bucket](https://cloud.ibm.com/docs/cloud-object-storage?topic=cloud-object-storage-upload)

Example json input of "COS Oracle Software Storage Configuration" deployment input for **RAC** deployment. All paths are mandatory for RAC.
```
{
  "cos_bucket_name": "oracle-rac-sw-bucket",
  "cos_oracle_database_sw_path": "V982583-01_193000_db.zip",
  "cos_oracle_grid_sw_path": "V982588-01_193000_grid.zip",
  "cos_oracle_opatch_file_path": "p6880880_190000_AIX64-5L.zip",
  "cos_oracle_ru_file_path": "p37641958_190000_AIX64-5L.zip",
  "cos_oracle_cluvfy_file_path": "cvupack_aix_7_ppc64.zip",
  "cos_region": "us-south"
}
```

The Oracle Patch Version (`ru_version`) must match the RU patch uploaded to COS.

### 2. Create COS Service Credentials
In the Cloud Object Instance, click on "Service Credentials" and click on "New Credential". Provide the "Name", set writer to the "Role" and click "Add".

Generate COS service credentials. Please refer to [COS Service Credentials](https://cloud.ibm.com/docs/cloud-object-storage?topic=cloud-object-storage-service-credentials)

Save the output JSON for the `ibmcloud_cos_service_credentials` variable.

### 3. Deploy via IBM Cloud Catalog

a. Go to IBM Cloud dashboard and create a new project. Refer to this link for more information about [Projects](https://cloud.ibm.com/docs/codeengine?topic=codeengine-manage-project)

b. Go to the catalog and search for oracle. Under community registry, select tile "Oracle on IBM Power Virtual Server".

c. In "Deployable architecture setup", select the project which was created in step 1.

d. Select the Architecture variation as "Oracle Database – RAC One Click"

e. Click "Configure and deploy"

f. Edit and validate the configuration:
   1.	Enter values for required input fields
   2.	Review and update the optional inputs if needed
   3.	Save the configuration
   4.	Click Validate, validation takes a few minutes
   5.	Click Deploy (Deploying the deployable architecture can take more than 3 hours. You are notified when the deployment is successful)
   6.	Review the outputs from the deployable architecture

After Deployment an Oracle RAC 19.X Multipurpose non-CDB Database will get created on the AIX nodes with the shared ASM disk groups, and a JFS2 file system is created on each node for archivelogs. You can connect to the AIX VMs from the Management host (VPC) or from the GUI console by resetting the root password.

## Oracle RAC Deployable Architecture Inputs

| Deployment Inputs | Terraform Input Variable | Description | Values |
|---|---|---|---|
| API Key | ibmcloud_api_key | IBM Cloud API key used to authenticate and provision resources. To generate an API key, see [Creating your IBM Cloud API key](https://www.ibm.com/docs/en/masv-and-l/cd?topic=cli-creating-your-cloud-api-key). | |
| Resource Name Prefix | prefix | Unique identifier prepended to all resources created by this template. | Use only lowercase letters with maximum 5 characters and allows only alpha-numeric and hyphen characters. Example: racdb |
| PowerVS Zone | powervs_zone | IBM Cloud data center zone where IBM PowerVS infrastructure will be created (e.g., dal10, eu-de-1). See all available zones at [IBM PowerVS locations](https://www.ibm.com/docs/en/power-virtual-server?topic=locations-cloud-regions). | Example: dal10 |
| PowerVS Resource Group Name | powervs_resource_group_name | Existing IBM Cloud resource group name. | Example: oracle-da |
| External Access IP (CIDR) | external_access_ip | This is the IP address of the machine from where you want to ssh into the deployed resources. It could be the IP of the workstation or CIDR of the IP address. | Example IP address format: 203.1.113.5/32, Example CIDR format: 203.1.0.0/16. Using 0.0.0.0/0 is insecure and allows login from any machine |
| SSH Public Key | ssh_public_key | RSA public key for VSI access. The key is stored temporarily and deleted after use. Note: For same region deployments the ssh key should be unique.  | n/a |
| SSH Private Key | ssh_private_key | RSA private key corresponding to the public key, used for internal Ansible automation. The key is stored temporarily and deleted after use. Save the key, helps in logging to AIX VSI. Note: For same region deployments the ssh key should be unique.  | n/a |
| Number of RAC Nodes | rac_nodes | Number of Oracle RAC nodes to create. At least 2 nodes are required. All nodes are created with the same AIX image and instance configuration. | 2, 3 or 4 (default: 2) |
| RAC Nodes Root User Password | root_password | Root user password for all Oracle RAC AIX virtual server instances. Password must be 8-30 characters long and contain at least one uppercase letter, one lowercase letter, one digit, and one special character. | n/a |
| Oracle Database Name (SID) | ora_sid | Name for the Oracle database, must be atleast 3 characters and not more than 8 characters. | Example: orcldb |
| Oracle SYS Password | ora_db_password | Password for Oracle database administrative users (SYS, SYSTEM). Password must be 8-30 characters long and contain at least one uppercase letter, one lowercase letter, one digit, and one special character. | n/a |
| Oracle Patch Version (RU) | ru_version | Oracle Release Update (RU) version applied to both Grid Infrastructure and the Database. It must match the RU patch zip uploaded to COS. | Example: 19.33 |
| Cluster Domain Name | cluster_domain | DNS domain name of the RAC cluster. A DNS zone for this domain is created on the Network Services VSI. | Default: da.com |
| RAC Cluster Name | cluster_name | Name of the Oracle Clusterware cluster. Use only alpha-numeric and hyphen characters. | Default: orac-cluster |
| Oracle Server Time Zone | time_zone | Time zone configured on all RAC nodes. | Default: America/Los_Angeles |
| Cloud Object Storage (COS) Credentials | ibmcloud_cos_service_credentials | JSON service credentials for the IBM Cloud Object Storage instance used to access the COS bucket. To generate credentials: IBM Cloud Console > Cloud Object Storage > your instance > Service Credentials > New credential. See [COS Service Credentials](https://cloud.ibm.com/docs/cloud-object-storage?topic=cloud-object-storage-service-credentials). | | <!-- pragma: allowlist secret -->
| COS Oracle Software Storage Configuration | ibmcloud_cos_configuration | IBM Cloud Object Storage (COS) bucket details containing Oracle RAC installation binaries (database, grid, RU, OPatch and cluvfy). All paths are mandatory. Do not add a leading `/` to any path. | |
| Resource Tags | pi_user_tags | List of tag names to apply to all IBM Cloud PowerVS instances and volumes created by this module. Cannot be null. | Example: ["oracledb"] |
| PowerVS Management Network CIDR (Optional) | powervs_management_network_cidr | Network range for the PowerVS management network. | Default: 10.51.0.0/24 |
| RAC Public Network CIDR (Optional) | rac_public_cidr | Network range of the RAC public network (client connections, node VIPs and SCAN). Private (RFC 1918) range with a prefix length of /24 or larger. The IPs .241 - .254 are reserved for the SCAN and node VIPs. Must not overlap with any other network. | Default: 172.16.10.0/24 |
| RAC Private Network 1 CIDR (Optional) | rac_private1_cidr | Network range of the first RAC private interconnect network. Private (RFC 1918) range with a prefix length of /28 or larger. Must not overlap with any other network. | Default: 10.60.30.0/28 |
| RAC Private Network 2 CIDR (Optional) | rac_private2_cidr | Network range of the second RAC private interconnect network. Private (RFC 1918) range with a prefix length of /28 or larger. Must not overlap with any other network. | Default: 10.50.20.0/28 |
| AIX OS Image Name | pi_aix_image_name | Name of the IBM PowerVS AIX boot image used to host the Oracle RAC nodes. Must be a valid AIX image available in the workspace. To list available images, run: `ibmcloud pi images`. | Example: 7300-04-02 |
| AIX Instance Configuration (CPU, Mem) (Optional) | pi_aix_instance | Configuration of each RAC node. Fields: `memory_gb` (minimum 24), `cores`, `core_type` (shared / capped / dedicated), `machine_type` (e.g., s1022 or e980), `pin_policy` (hard / soft), `health_status`. | |
| PowerVS Placement Policy (Optional) | pi_replication_policy | Placement policy of the RAC nodes. `anti-affinity` (recommended) spreads nodes across hosts, `affinity` places them on the same host, `none` applies no constraint. | Default: anti-affinity |
| Oracle Software Binary Disks (Optional) | pi_oravg_volume | Disk configuration of the node-local Oracle software volume group (oravg). Total size (size x count) must be at least 120 GB. Fields: `size` (GB), `count`, `tier`. | |
| Database Data Disks (Optional) | pi_data_volume | Disk configuration of the shared DATA ASM disk group. Fields: `size` (GB), `count`, `tier`. | |
| Redo Log Disks (Optional) | pi_redo_volume | Disk configuration of the shared REDO ASM disk group. Fields: `size` (GB), `count`, `tier`. | |
| Redo Log Member Size in MB | redolog_size_in_mb | Size of each redo log member in megabytes. Recommended minimum is 500 MB for production workloads. | Example: 1024 |
| NFS Server Configuration (Optional) | nfs_server_config | Configuration for the NFS server. 'size' is in GB, 'iops' is maximum input/output operation performance bandwidth per second, 'mount_path' defines the target mount point on os. | n/a |
| Client-to-Site VPN Configuration (Optional) | client_to_site_vpn | VPN configuration - the client ip pool to access the environment. If enabled, then a Secret Manager instance is also provisioned with certificates generated. | Example: client_ip_pool: "162.140.0.0/16", enable: true or false |
| VPC Subnet CIDRs (Optional) | vpc_subnet_cidrs | CIDR values for the VPC subnets to be created. Must be new IP pools to avoid collision with existing networks. It is customer responsibility that none of the defined networks collide, including the PowerVS subnets and VPN client pool. Refer to [Power Virtual Server Landing Zone](https://cloud.ibm.com/docs/powervs-vpc?topic=powervs-vpc-landing-zone-preset). | |
| VPC Intel VSI OS Images (Optional) | vpc_intel_images | Stock OS image names for creating VPC landing zone VSI instances: RHEL (management and network services) and SLES (monitoring). Refer to [Stock Images](https://cloud.ibm.com/infrastructure/compute/stockImages) for the list of available images. | Example: rhel_image: ibm-redhat-9-4-amd64-sap-applications-5 |
| Secrets Manager Service Plan (Optional) | sm_service_plan | This needs to be configured when Client-to-Site VPN is required. Service plan for a new Secrets Manager instance. Only used when existing_sm_instance_guid is not set | Standard or Trial |
| Existing Secrets Manager GUID (Optional) | existing_sm_instance_guid | This needs to be configured when Client-to-Site VPN is required. GUID of an existing Secrets Manager instance. Leave blank to provision a new one. | |
| Existing Secrets Manager Region (Optional) | existing_sm_instance_region | This needs to be configured when Client-to-Site VPN is required. Region of the existing Secrets Manager instance. Required only when existing_sm_instance_guid is provided. | |

## Post-Deployment

### Access the Environment

1. **SSH to Baston/Management host via Floating IP and then connect to Network services Host**:
   ```bash
   ssh -i <rsa-prvt-key> root@<access_host_or_ip>
   ```
  If you are using client-to-site vpn, you can directly login to Management Host

2. **SSH to an Oracle RAC AIX Instance** (management IPs are listed in the `rac_cluster_nodes` output):
   ```bash
   ssh -i <rsa-prvt-key> root@<rac_node_management_ip>
   ```

3. **Connect to Oracle Database**:
   ```bash
   su - oracle
   sqlplus / as sysdba
   ```

4. **Connect through the SCAN**: the SCAN name and IPs are listed in the `rac_scan_name` and `rac_scan_ips` outputs. The SCAN name is resolved by the DNS server on the Network Services VSI.

### Verify Installation

As the Grid Infrastructure owner:

```bash
# Check cluster resources
crsctl stat res -t

# Check ASM diskgroups
asmcmd lsdg
```

As the oracle user:

```bash
# Check database status on all nodes
srvctl status database -d <ora_sid>
```

```sql
-- Check instances of the cluster
SELECT inst_id, instance_name, status FROM gv$instance;

-- Check ASM diskgroups
SELECT name, state, total_mb, free_mb FROM v$asm_diskgroup;

-- Check tablespaces
SELECT tablespace_name, status FROM dba_tablespaces;
```

## Troubleshooting

### Common Issues

1. **Deployment Fails During Oracle Installation**
   - Check COS credentials are valid
   - Verify all five Oracle binaries are uploaded correctly and `ru_version` matches the RU patch
   - Check AIX instances have sufficient resources (at least 24 GB memory)

2. **Cannot Access Management Host**
   - Verify `external_access_ip` includes your IP
   - Check security group rules
   - Ensure floating IP is assigned

3. **Network Services Not Working**
   - Check Transit Gateway connections
   - Verify PowerVS network configuration
   - Review Ansible execution logs

4. **VIP or SCAN Not Reachable**
   - Verify ARP broadcast is enabled on the PowerVS workspace
   - Verify the cluster domain zone resolves on the Network Services VSI (`dig @<dns_host_or_ip> orac-scan.<cluster_domain>`)

5. **Oracle Binaries Not Found on the Nodes**
   - Verify the NFS share is mounted at `/nfs` on the AIX nodes (`df -g /nfs`)

### Known Issues

**ConfigTools fails with rc 255 (CVU clock sync check) on AIX 7.3.4**

- **Affected version**: AIX 7.3.4 only (for example, `oslevel -s` returns `7300-04-02-2633`).
- **Symptom**: During Oracle RAC 19.27 installation, ConfigTools fails with `rc: 255` and `[WARNING] [INS-43080] Some of the configuration assistants failed, were cancelled or skipped. Exit Status is -1`. The Cluster Verification Utility (CVU) clock sync check reports that `xntpd` is not running.
- **Cause**: The Oracle utility calls the legacy `/usr/sysv/bin/ps` command, which AIX 7.3.4 removed. See [AIX 7.3.4 Release Notes, Removed Legacy Commands and Filesets](https://www.ibm.com/docs/en/ssw_aix_73/pdf/rnbase734_pdf.pdf). If other Oracle utilities depend on the removed commands or filesets, Oracle must update them for AIX 7.3.4.
- **Action**: Rerun the deployment and ignore the error. The installation then completes successfully.

### Logs Location

- **Ansible Logs**: `/tmp/ansible-*.log` on Network Services VSI
- **Oracle Installation Logs**: `/tmp/oracle_install.log` on AIX instance
- **Terraform Logs**: Set `TF_LOG=DEBUG` for detailed output

## Support

- **GitHub Issues**: [terraform-ibm-oracle-powervs-da/issues](https://github.com/terraform-ibm-modules/terraform-ibm-oracle-powervs-da/issues)
- **IBM Cloud Docs**: [Power Virtual Server Documentation](https://cloud.ibm.com/docs/power-iaas)
- **Community**: IBM Cloud Community Forums

## License

This solution is licensed under the Apache License 2.0. See LICENSE file for details.

## Contributing

Contributions are welcome! Please read CONTRIBUTING.md for guidelines.
