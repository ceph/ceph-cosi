# cosi-driver-ceph

Sample Driver that provides reference implementation for Container Object Storage Interface (COSI) API for [Ceph Object Store aka RADOS Gateway (RGW)](https://docs.ceph.com/en/latest/man/8/radosgw/)

This driver implements the COSI `v1alpha2` API (`objectstorage.k8s.io/v1alpha2`, gRPC package `sigs.k8s.io.cosi.v1alpha2`). The `v1alpha1` API is no longer supported.

| Feature                  | Support                                                                  |
| ------------------------ | ------------------------------------------------------------------------ |
| Object protocols         | `S3`                                                                     |
| Authentication types     | `Key`                                                                    |
| Bucket provisioning      | Dynamic (`DriverGenerateBucketId` + `DriverCreateBucket`) and static (`DriverGetBucket`) |
| Access provisioning      | 2-phase: `DriverGenerateBucketAccessId` + `DriverGrantBucketAccess`      |

## Installing CRDs and COSI controller

```console
kubectl apply -k 'https://github.com/kubernetes-sigs/container-object-storage-interface//?ref=release-0.2'
```

This installs the `v1alpha2` CRDs and the COSI controller. The following pod will be running in the container-object-storage-system namespace :

```console
NAME                                                   READY   STATUS    RESTARTS   AGE
container-object-storage-controller-64ff5586fb-jl96b   1/1     Running   0          2d6h
```

## Building, Installing, Setting Up

Code can be compiled using:

```bash
make build
```

Now build docker image and provide tag as `ceph/ceph-cosi-driver:latest`

```console
make container
Sending build context to Docker daemon  41.95MB
Step 1/5 : FROM gcr.io/distroless/static:latest
 ---> 1d9948f921db
Step 2/5 : LABEL maintainers="Ceph COSI Authors"
 ---> Using cache
 ---> 8659e9813ec5
Step 3/5 : LABEL description="Ceph COSI driver"
 ---> Using cache
 ---> 0c55b21ff64f
Step 4/5 : COPY ./cmd/ceph-cosi-driver/ceph-cosi-driver ceph-cosi-driver
 ---> a21275402998
Step 5/5 : ENTRYPOINT ["/ceph-cosi-driver"]
 ---> Running in 620bfa992683
Removing intermediate container 620bfa992683
 ---> 09575229056e
Successfully built 09575229056e

docker tag ceph-cosi-driver:latest ceph/ceph-cosi-driver:latest
```

Now start the sidecar and cosi driver with:

```console
kubectl apply -k .
kubectl -n ceph-cosi-driver get pods
NAME                                         READY   STATUS    RESTARTS   AGE
objectstorage-provisioner-6c8df56cc6-lqr26   2/2     Running   0          26h
```

## Create Bucket Requests, Bucket Access Request and consuming it in App

```console
kubectl create -f examples/bucketclass.yaml
kubectl create -f examples/bucketclaim.yaml
kubectl create -f examples/bucketaccessclass.yaml
kubectl create -f examples/bucketaccess.yaml
```

Need to provide access details for RGW server via secret and it needs to be referenced in BucketAccessClass and BucketClass. In `v1alpha2` these parameters are set under `spec.parameters` of both classes:

```yaml
spec:
  parameters:
    objectStoreUserSecretName: <secret name>
    objectStoreUserSecretNamespace: <namespace>
```

The classes and requests map to the `v1alpha2` API as follows:

| Resource            | Notes for this driver                                                                                                   |
| ------------------- | ----------------------------------------------------------------------------------------------------------------------- |
| `BucketClass`       | `spec.driverName`, `spec.deletionPolicy` and `spec.parameters`                                                          |
| `BucketClaim`       | `spec.protocols` must contain `S3`                                                                                      |
| `BucketAccessClass` | `spec.authenticationType` must be `Key`; `spec.multiBucketAccess` may be `SingleBucket` or `MultipleBuckets` (see [Known limitations](#known-limitations)) |
| `BucketAccess`      | `spec.protocol: S3`; buckets are listed under `spec.bucketClaims[]` with `bucketClaimName`, `accessModes` and `accessSecretName` |

`accessModes` accepts `ReadWrite`, `ReadOnly` or `WriteOnly` per category (`objectData`, `objectMetadata`, `bucketMetadata`). The driver currently grants the same bucket policy regardless of the requested mode (see [Known limitations](#known-limitations)).

With the `v1alpha2` API, bucket info and credentials are stored as individual keys in the secret named by `accessSecretName` in the BucketAccess:

| Key                       | Example value                          |
| ------------------------- | -------------------------------------- |
| `COSI_PROTOCOL`           | `S3`                                   |
| `BUCKET_NAME`             | `bc-$uuid`                             |
| `AWS_ENDPOINT_URL`        | `https://rook-ceph-my-store:443`       |
| `AWS_S3_ADDRESSING_STYLE` | `path`                                 |
| `AWS_ACCESS_KEY_ID`       | `AKIAIOSFODNN7EXAMPLE`                 |
| `AWS_SECRET_ACCESS_KEY`   | `wJalrXUtnFEMI/K...`                   |

Since the keys are named after the standard AWS environment variables, an app can consume the secret directly as environment variables:

```yaml
spec:
  containers:
    - name: app
      envFrom:
        - secretRef:
            name: sample-access-secret
```

An example for awscli pods can be found at `examples/awscliapppod.yaml`, for instance:

```console
kubectl create -f examples/awscliapppod.yaml
kubectl exec -it awscli -- sh -c 'aws s3 ls s3://$BUCKET_NAME --endpoint-url $AWS_ENDPOINT_URL'
```

## Known limitations

1. Handle access policies for Bucket Access Request. The requested `accessModes` are not yet mapped to different bucket policies.
2. Only the `S3` protocol and `Key` authentication type are supported. The driver always provisions access keys, so use `authenticationType: Key` on the BucketAccessClass; `ServiceAccount` is not implemented.
3. In [RGW IAM mode](#rgw-iam-accounts), each IAM user is scoped to a single bucket, so a BucketAccess must reference exactly one BucketClaim.

## Configuration Options

| Option                    | Default value                          | Description                                                        |
| ------------------------- | -------------------------------------- | -------------------------------------------------------------------|
| `--driver-address`        | `unix:///var/lib/cosi/cosi.sock`       | COSI driver address, must be an absolute `unix://` socket path; other schemes are rejected at startup |
| `--driver-prefix`         |  _empty_                               | prefix added before name, e.g, `<prefix>.ceph.objectstorage.k8s.io`|

### RGW IAM accounts

With Ceph Squid or later, you can use an existing RGW IAM account. Configure the credentials Secret as you would for an RGW user without an account, using `AccessKey`, `SecretKey`, and `Endpoint`. Use account root credentials or credentials with bucket and IAM management permissions. Reference the Secret using `objectStoreUserSecretName` and `objectStoreUserSecretNamespace`.

Set these parameters identically under `spec.parameters` of **both** BucketClass and BucketAccessClass. Use `authenticationType: Key` on BucketAccessClass:

```yaml
spec:
  parameters:
    objectStoreUserSecretName: <secret name>
    objectStoreUserSecretNamespace: <namespace>
    userProvisioningMode: iam
    rgwAccountID: <account ID>
    rgwTenant: <tenant> # omit for an account without a tenant
```

Buckets belong to the account; the credentials determine their tenant. Each BucketAccess gets an IAM user, key, and policy limited to its bucket, so in IAM mode a BucketAccess must reference exactly one BucketClaim (use a BucketAccessClass with `multiBucketAccess: SingleBucket`). The IAM user name is generated during `DriverGenerateBucketAccessId` and is reported as the access's account ID. The driver stores the key in an internal Secret for retries and removes its IAM resources and Secret on revoke.

Omitting `userProvisioningMode` or setting it to `adminops` selects the default RGW Admin Ops mode.

## Integration with Rook

The ceph cosi driver integrates with [Rook](https://rook.io/) from v1.12 onwards to provide object storage for Kubernetes applications. More details can be found [here](https://rook.io/docs/rook/v1.12/Storage-Configuration/Object-Storage-RGW/cosi/).

### RGW IAM accounts managed by Rook

Follow Rook's [Object Store Accounts guide](https://rook.io/docs/rook/latest/Storage-Configuration/Object-Storage-RGW/ceph-object-accounts/) to create a `CephObjectStoreAccount`. Once the account is ready, retrieve its ID and root credentials Secret name:

```sh
kubectl -n rook-ceph get cephobjectstoreaccount my-account \
  -o jsonpath='{.status.accountID}{"\n"}{.status.rootAccountSecretName}{"\n"}'
```

Use the reported `accountID` from the account status as `rgwAccountID`. Copy `AccessKey` and `SecretKey` from the reported Secret into a COSI provisioning Secret, adding `Endpoint` with the RGW S3 endpoint URL. Reference that provisioning Secret through `objectStoreUserSecretName` and `objectStoreUserSecretNamespace` on both classes, together with the parameters described under [RGW IAM accounts](#rgw-iam-accounts).

Alternatively, use a `CephObjectStoreUser` associated with the account through `spec.accountRef.name`, as described in the Rook guide. Account users have no permissions by default; grant the user bucket and IAM management permissions before using its credentials for COSI provisioning.

## Community, discussion, contribution, and support

You can reach the maintainers of this project at:

- [Slack](https://kubernetes.slack.com/messages/sig-storage)
- [Mailing List](https://groups.google.com/forum/#!forum/kubernetes-sig-storage)

## Code of conduct

Participation in the Kubernetes community is governed by the [Kubernetes Code of Conduct](code-of-conduct.md).
