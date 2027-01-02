# Changelog

## [0.4.0](https://github.com/bitwise-media-group/ktiro-app-manifests/compare/v0.3.1...v0.4.0) (2027-01-02)


### ⚠ BREAKING CHANGES

* modules/google's secrets output is gone, as are the KTIRO_DATABASE_PASSWORD_SECRET and KTIRO_DATABASE_MIGRATOR_PASSWORD_SECRET seed variables; KTIRO_DATABASE_AUTH defaults to cert, and a cnpg cluster must elect cert-manager.

### Features

* **agent-runtime:** install agentgateway under its own image policy ([0daafb1](https://github.com/bitwise-media-group/ktiro-app-manifests/commit/0daafb16a8c5f25b6ac564b67f7ec2210c25afab))
* **agentgateway:** mirror the agentgateway CRD and controller charts ([14c9772](https://github.com/bitwise-media-group/ktiro-app-manifests/commit/14c9772a7b735c4dded7d7923e6773d0a9ef04d9))
* **google:** add the agent runtime's snapshot bucket and keys ([b41ee2d](https://github.com/bitwise-media-group/ktiro-app-manifests/commit/b41ee2dd9c08e1fc2e89e368b3a966624d8c71fe))
* **kagent:** mirror the kagent CRD and controller charts ([6282528](https://github.com/bitwise-media-group/ktiro-app-manifests/commit/6282528284fa4d6fdbca535d95e62172b088e0a7))
* log in to the database by client certificate ([50f45f8](https://github.com/bitwise-media-group/ktiro-app-manifests/commit/50f45f81e4876aff0f54cec1fd3f8786e9d8b08c))
* **mirror:** move Substrate to 1.1.0 and kagent to 1.1.1 ([b1405f9](https://github.com/bitwise-media-group/ktiro-app-manifests/commit/b1405f99ea6c0b53264aa419d2cd92a537b69100))
* **mirror:** publish an agent runtime mirror signed as this repository ([5c06eb1](https://github.com/bitwise-media-group/ktiro-app-manifests/commit/5c06eb118fdfc47dbafa0b9079635e03e46f7a5e))
* **runtime:** build the one-time bootstrap image ([13baee5](https://github.com/bitwise-media-group/ktiro-app-manifests/commit/13baee531139c90a0536d83b820e576c247348b8))
* **runtime:** install Agent Substrate and kagent ([2b768f7](https://github.com/bitwise-media-group/ktiro-app-manifests/commit/2b768f76a5b05aa20b2b1f8e78f104bf751f3a40))
* **substrate:** mirror the Agent Substrate charts ([eda8b85](https://github.com/bitwise-media-group/ktiro-app-manifests/commit/eda8b85c940720e32daaee5d830cf662c2e0e605))


### Bug Fixes

* **deps:** update bitwise-media-group/github-workflows action to v8.5.1 ([#25](https://github.com/bitwise-media-group/ktiro-app-manifests/issues/25)) ([c6a30ec](https://github.com/bitwise-media-group/ktiro-app-manifests/commit/c6a30ecddcfbd8b5419cf79185fe48cf64b6ebd6))
* **deps:** update bitwise-media-group/github-workflows action to v9 ([#40](https://github.com/bitwise-media-group/ktiro-app-manifests/issues/40)) ([15e677b](https://github.com/bitwise-media-group/ktiro-app-manifests/commit/15e677b64ddd039ae8711d19cd57ba3765e9bcda))
* **deps:** update bitwise-media-group/github-workflows action to v9.0.1 ([#53](https://github.com/bitwise-media-group/ktiro-app-manifests/issues/53)) ([9a2684d](https://github.com/bitwise-media-group/ktiro-app-manifests/commit/9a2684da21c4c9450c309a9fa997ac4801193d4d))
* **deps:** update jdx/mise-action action to v5.4.0 ([#16](https://github.com/bitwise-media-group/ktiro-app-manifests/issues/16)) ([5f905b5](https://github.com/bitwise-media-group/ktiro-app-manifests/commit/5f905b53d7fca47512b18a9726fa48992b8d220a))
* **deps:** update jdx/mise-action action to v5.5.0 ([#18](https://github.com/bitwise-media-group/ktiro-app-manifests/issues/18)) ([5a9806b](https://github.com/bitwise-media-group/ktiro-app-manifests/commit/5a9806b37d26e783e59ddabea36cb488f8ee2b89))
* **deps:** update jdx/mise-action action to v5.6.0 ([#26](https://github.com/bitwise-media-group/ktiro-app-manifests/issues/26)) ([67c34ad](https://github.com/bitwise-media-group/ktiro-app-manifests/commit/67c34ad5c07b8fb2af7278ff3f9e38c8209fda9d))
* **deps:** update jdx/mise-action action to v5.6.1 ([#33](https://github.com/bitwise-media-group/ktiro-app-manifests/issues/33)) ([4d6d7d9](https://github.com/bitwise-media-group/ktiro-app-manifests/commit/4d6d7d9718296ef0effa98d1f070ef4fc92d9ecc))
* **deps:** update jdx/mise-action action to v5.6.2 ([#36](https://github.com/bitwise-media-group/ktiro-app-manifests/issues/36)) ([11fd2b2](https://github.com/bitwise-media-group/ktiro-app-manifests/commit/11fd2b23c6f90eac1394a150bebe5546689859ba))
* **deps:** update jdx/mise-action action to v5.7.0 ([#45](https://github.com/bitwise-media-group/ktiro-app-manifests/issues/45)) ([df1a857](https://github.com/bitwise-media-group/ktiro-app-manifests/commit/df1a85731ff84d7120022632367397759acf02d9))
* **deps:** update jdx/mise-action action to v5.7.1 ([#47](https://github.com/bitwise-media-group/ktiro-app-manifests/issues/47)) ([5ed92d6](https://github.com/bitwise-media-group/ktiro-app-manifests/commit/5ed92d62554ed10c94d92e08d77ad2e0b8246dcb))
* **deps:** update jdx/mise-action action to v5.8.0 ([#48](https://github.com/bitwise-media-group/ktiro-app-manifests/issues/48)) ([213145c](https://github.com/bitwise-media-group/ktiro-app-manifests/commit/213145c431fec99a7688b6ccd34325a6709d9eb6))

## [0.3.1](https://github.com/bitwise-media-group/ktiro-app-manifests/compare/v0.3.0...v0.3.1) (2026-11-30)


### Bug Fixes

* **deps:** source the cluster modules from the Terraform registry ([412416d](https://github.com/bitwise-media-group/ktiro-app-manifests/commit/412416d6b27a7202d592b4dc9ec8396354f6786f))

## 0.3.0 (2026-11-30)


### Features

* deploy ktiro as an application image ([6572fb8](https://github.com/bitwise-media-group/ktiro-app-manifests/commit/6572fb817d9730034418945767fc2317824736b4))


### Bug Fixes

* **deps:** pin the cluster modules to tagged releases ([006fee8](https://github.com/bitwise-media-group/ktiro-app-manifests/commit/006fee8601240e289b996d5144fe707b03ea6540))
* **deps:** update bitwise-media-group/github-workflows action to v8.5.0 ([#3](https://github.com/bitwise-media-group/ktiro-app-manifests/issues/3)) ([5a6ee97](https://github.com/bitwise-media-group/ktiro-app-manifests/commit/5a6ee97cae64469ecbaa48c2359504012ee6b9a2))
