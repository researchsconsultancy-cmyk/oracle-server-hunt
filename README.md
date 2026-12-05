# oracle-server-hunt

Retries creating `web-server`, an Always Free Ampere A1 instance in Oracle Cloud Johannesburg (af-johannesburg-1), until capacity is available.

- Each run tries every 5 minutes for about 4 hours, then starts the next run itself. An hourly schedule restarts it if the chain breaks. It can also be started by hand from the Actions tab.
- Tries 2 OCPU / 12 GB first, then 1 OCPU / 6 GB. Ubuntu 24.04, 100 GB boot volume.
- Creates the network if missing (`web-vcn`, `web-subnet`) and opens ports 22, 80 and 443.
- On success it opens an issue with the public IP and disables itself.

Secrets: `OCI_USER_OCID`, `OCI_TENANCY_OCID`, `OCI_FINGERPRINT`, `OCI_PRIVATE_KEY`.
