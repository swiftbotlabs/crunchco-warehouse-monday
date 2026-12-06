/// Warehouse inventory lots with expiry buckets relative to the business date (CrunchCo.Config.AsOf).
Class CrunchCo.BI.InventoryCube Extends %DeepSee.CubeDefinition [ DependsOn = (SC.Data.ProductInventory, CrunchCo.BI.Util) ]
{

XData Cube [ XMLNamespace = "http://www.intersystems.com/deepsee" ]
{
<cube xmlns="http://www.intersystems.com/deepsee" name="CrunchCoInventory" displayName="CrunchCo Inventory"
 description="Inventory lots by product and expiry bucket" sourceClass="SC.Data.ProductInventory"
 countMeasureName="%COUNT" defaultListing="Lots" disabled="false">
  <dimension name="product" displayName="Product" hasAll="false">
    <hierarchy name="H1">
      <level name="category" displayName="Category" sourceExpression="##class(CrunchCo.BI.Util).ProductCategory(%source.productId)" nullReplacement="Other"/>
      <level name="name" displayName="Item" sourceExpression="##class(CrunchCo.BI.Util).ProductName(%source.productId)"/>
    </hierarchy>
  </dimension>
  <dimension name="expiry" displayName="Expiry bucket" hasAll="false">
    <hierarchy name="H1">
      <level name="bucket" displayName="Expiry bucket" sourceExpression="##class(CrunchCo.BI.Util).ExpiryBucket(%source.expirationDate)"/>
    </hierarchy>
  </dimension>
  <dimension name="shippable" displayName="Shippable" hasAll="false">
    <hierarchy name="H1">
      <level name="status" displayName="Shippable" sourceExpression="##class(CrunchCo.BI.Util).Shippability(%source.expirationDate)"/>
    </hierarchy>
  </dimension>
  <dimension name="location" displayName="Location" hasAll="false">
    <hierarchy name="H1">
      <level name="id" displayName="Location" sourceProperty="siteLocationId"/>
    </hierarchy>
  </dimension>
  <measure name="quantity" displayName="Quantity" sourceProperty="quantity" aggregate="SUM" type="number"/>
  <measure name="value" displayName="Value (USD)" sourceExpression="%source.quantity*##class(CrunchCo.BI.Util).UnitCost(%source.productId)" aggregate="SUM" type="number" formatString="$#,#"/>
  <listing name="Lots" fieldList="uid,productId,siteLocationId,quantity,quantityUom,expirationDate"/>
</cube>
}

}
