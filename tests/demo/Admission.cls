/// Demo: an admission record.
Class HCCSCDemo.Admission Extends Ens.Request
{

Property PatientName As %String(MAXLEN = 200);

Property Category As %String;

Property ReviewedBy As %String(MAXLEN = 100);

Property Allergies As list Of %String(MAXLEN = 200);

}
