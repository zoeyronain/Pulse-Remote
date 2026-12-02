# iAdb-api (vendored)

Source of [FileContainer/iAdb-api](https://github.com/FileContainer/iAdb-api) (MIT, see `LICENSE`),
commit `10e7456a012dbba02f67f429643542d7d3c8c620`, built from source instead of the prebuilt `.aar`s:

- `aidl/com/iadb/server/*.aidl` from `src/aidl`
- `Iadb*.java`, `SystemServiceHelper.java` from `src/api`
- `IadbProvider.java`, `api/Container.java` from `src/provider`
- `IadbApiConstants.java` from `src/shared`

`shared/BuildConfig.java` replaces the shared module's generated BuildConfig. The rest of the shared
module (hidden-API compat helpers) isn't used. Pulse Remote uses it to read
`/sdcard/Android/data/com.lovense.wear` through the iAdb app (`com.iadb.helper`).
