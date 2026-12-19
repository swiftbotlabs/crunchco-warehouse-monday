# Contest dataset (not stored here)

The CrunchCo CSV files come from the organisers' setup repository,
[sc-developer-contest-setup](https://github.com/isc-chlangle/sc-developer-contest-setup/tree/90f15b90705043aab2cd79092db925acc3604a62/dataset)
at the pinned commit `90f15b9`. As the organisers asked, they are not kept in this repository: the installer
(`CrunchCo.Setup.Installer`, step 1) downloads them with `CrunchCo.Setup.Loader.FetchDataset` and checks each file
against `SHA256SUMS` before loading. A file that is already present with the right checksum is not downloaded again.

To fetch them by hand (for example on a machine without Docker):

```objectscript
write ##class(CrunchCo.Setup.Loader).FetchDataset("/home/irisowner/crunchco/data/dataset")
```

The dataset is MIT-licensed by InterSystems Corporation (`LICENSE-dataset`).
