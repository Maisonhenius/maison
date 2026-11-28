-- 017 — Prices include taxes + duties; delivery is added on top (owner decision 2026-11-28).
-- Countries worldwide (unlimited), each with a delivery fee and any number of
-- charges (Tax / VAT, Customs duties, Other fee). Replaces the step-3 zone tables
-- (016), which are left in place but no longer used.
--
-- Additive only. Run once in the Supabase SQL Editor (safe to run again).
-- RLS on, no policies: only the website server reads and writes these tables.

CREATE TABLE IF NOT EXISTS sale_countries (
  country       text PRIMARY KEY,                        -- ISO code, e.g. AE
  enabled       boolean NOT NULL DEFAULT true,           -- shown at checkout
  delivery_fee  numeric(10,2) NOT NULL DEFAULT 0 CHECK (delivery_fee >= 0),
  updated_by    text NOT NULL DEFAULT '',
  updated_at    timestamptz NOT NULL DEFAULT now()
);
ALTER TABLE sale_countries ENABLE ROW LEVEL SECURITY;

CREATE TABLE IF NOT EXISTS country_charges (
  id           uuid PRIMARY KEY DEFAULT gen_random_uuid(),
  country      text NOT NULL,
  region       text NOT NULL DEFAULT '',                 -- '' = whole country, else e.g. a US state code
  name         text NOT NULL,                            -- shown on the invoice, e.g. "VAT 5%"
  kind         text NOT NULL CHECK (kind IN ('tax', 'duty', 'fee')),
  method       text NOT NULL DEFAULT 'percent' CHECK (method IN ('percent', 'fixed')),
  value        numeric(10,4) NOT NULL DEFAULT 0 CHECK (value >= 0),
  compound     boolean NOT NULL DEFAULT false,           -- % worked out on product + the charges above it
  on_delivery  boolean NOT NULL DEFAULT false,           -- also included in the delivery fee
  source_url   text NOT NULL DEFAULT '',
  checked_on   date,
  note         text NOT NULL DEFAULT '',
  sort         integer NOT NULL DEFAULT 0,
  updated_by   text NOT NULL DEFAULT '',
  updated_at   timestamptz NOT NULL DEFAULT now()
);
CREATE INDEX IF NOT EXISTS country_charges_country ON country_charges (country, sort);
ALTER TABLE country_charges ENABLE ROW LEVEL SECURITY;

-- What each order was sold with (kept for good; later rate changes never alter it).
DO $$ BEGIN ALTER TABLE orders ADD COLUMN product_net numeric(10,2);
EXCEPTION WHEN duplicate_column THEN NULL; END $$;
DO $$ BEGIN ALTER TABLE orders ADD COLUMN duty_amount numeric(10,2) NOT NULL DEFAULT 0;
EXCEPTION WHEN duplicate_column THEN NULL; END $$;
DO $$ BEGIN ALTER TABLE orders ADD COLUMN other_fees_amount numeric(10,2) NOT NULL DEFAULT 0;
EXCEPTION WHEN duplicate_column THEN NULL; END $$;
DO $$ BEGIN ALTER TABLE orders ADD COLUMN delivery_net numeric(10,2);
EXCEPTION WHEN duplicate_column THEN NULL; END $$;
DO $$ BEGIN ALTER TABLE orders ADD COLUMN price_breakdown jsonb NOT NULL DEFAULT '[]'::jsonb;
EXCEPTION WHEN duplicate_column THEN NULL; END $$;

-- Starting point: the 13 countries sold today, delivery USD 25 each (owner: start at $25).
INSERT INTO sale_countries (country, delivery_fee, updated_by)
SELECT c, 25, 'migration 017'
FROM unnest(ARRAY['JO','AE','SA','KW','BH','OM','QA','LB','EG','US','GB','FR','DE']) AS c
WHERE NOT EXISTS (SELECT 1 FROM sale_countries);

-- Default rates from official government sources (checked 2026-11-28), all editable on
-- Admin > Countries, taxes & duties. Jordan, Lebanon and the Egypt table tax: set by the owner.
-- Duties: the GCC 5% is the general common external tariff (perfume line not separately confirmed).
INSERT INTO country_charges (country, name, kind, method, value, compound, on_delivery, source_url, checked_on, note, sort, updated_by)
SELECT * FROM (VALUES
  ('AE','Customs duties 5%','duty','percent',5,false,false,'https://www.fca.gov.ae/en/homerightmenu/pages/uniongccstates.aspx?SelectedTab=9',DATE '2026-11-28','GCC common tariff, general rate',0,'migration 017'),
  ('AE','VAT 5%','tax','percent',5,true,true,'https://tax.gov.ae/en/faqs',DATE '2026-11-28','',1,'migration 017'),
  ('SA','Customs duties 5%','duty','percent',5,false,false,'https://www.fca.gov.ae/en/homerightmenu/pages/uniongccstates.aspx?SelectedTab=9',DATE '2026-11-28','GCC common tariff, general rate',0,'migration 017'),
  ('SA','VAT 15%','tax','percent',15,true,true,'https://zatca.gov.sa/en/HelpCenter/guidelines/Documents/Guideline-on-Imports-and-Exports-under-VAT-Provision.pdf',DATE '2026-11-28','',1,'migration 017'),
  ('BH','Customs duties 5%','duty','percent',5,false,false,'https://www.fca.gov.ae/en/homerightmenu/pages/uniongccstates.aspx?SelectedTab=9',DATE '2026-11-28','GCC common tariff, general rate',0,'migration 017'),
  ('BH','VAT 10%','tax','percent',10,true,true,'https://www.bahrain.bh/wps/portal/en/BNP/GSX-UI-AllEntities/GSX-UI-EntityDetails?entityID=55',DATE '2026-11-28','',1,'migration 017'),
  ('OM','Customs duties 5%','duty','percent',5,false,false,'https://www.fca.gov.ae/en/homerightmenu/pages/uniongccstates.aspx?SelectedTab=9',DATE '2026-11-28','GCC common tariff, general rate',0,'migration 017'),
  ('OM','VAT 5%','tax','percent',5,true,true,'https://tms.taxoman.gov.om/portal/tax-rate',DATE '2026-11-28','',1,'migration 017'),
  ('KW','Customs duties 5%','duty','percent',5,false,false,'https://www.fca.gov.ae/en/homerightmenu/pages/uniongccstates.aspx?SelectedTab=9',DATE '2026-11-28','GCC common tariff, general rate',0,'migration 017'),
  ('QA','Customs duties 5%','duty','percent',5,false,false,'https://www.fca.gov.ae/en/homerightmenu/pages/uniongccstates.aspx?SelectedTab=9',DATE '2026-11-28','GCC common tariff, general rate',0,'migration 017'),
  ('JO','General sales tax 16%','tax','percent',16,false,true,'https://istd.gov.jo',DATE '2026-11-28','Rate set by the owner',0,'migration 017'),
  ('LB','VAT 11%','tax','percent',11,false,true,'https://www.finance.gov.lb/en-us/Finance/Rep-Pub/DRI-MOF/PFR/Public%20Finance%20Monitor/Annual%202017-%20Final%20version.pdf',DATE '2026-11-28','Rate set by the owner (11% from 2018)',0,'migration 017'),
  ('EG','Table tax 8%','tax','percent',8,false,false,'https://www.eta.gov.eg/sites/default/files/2024-02/Law-english-no.67-2016.pdf.pdf',DATE '2026-11-28','Rate set by the owner (VAT law table, perfumes)',0,'migration 017'),
  ('EG','VAT 14%','tax','percent',14,true,true,'https://www.eta.gov.eg/sites/default/files/2024-02/VAT-Executive-Regulations-English.pdf',DATE '2026-11-28','',1,'migration 017'),
  ('US','Customs duties 0%','duty','percent',0,false,false,'https://hts.usitc.gov/search?query=3303.00.30.00',DATE '2026-11-28','HTS 3303.00.30, general rate Free. Sales tax: add per state',0,'migration 017'),
  ('GB','Customs duties 0%','duty','percent',0,false,false,'https://www.trade-tariff.service.gov.uk/commodities/3303001000',DATE '2026-11-28','',0,'migration 017'),
  ('GB','VAT 20%','tax','percent',20,true,true,'https://www.gov.uk/vat-rates',DATE '2026-11-28','',1,'migration 017'),
  ('FR','Customs duties 0%','duty','percent',0,false,false,'https://eur-lex.europa.eu/legal-content/EN/TXT/HTML/?uri=OJ%3AL%3A2020%3A361%3AFULL',DATE '2026-11-28','EU tariff 3303 00 10: Free',0,'migration 017'),
  ('FR','TVA 20%','tax','percent',20,true,true,'https://www.impots.gouv.fr/particulier/plusieurs-taux-de-tva',DATE '2026-11-28','',1,'migration 017'),
  ('DE','Customs duties 0%','duty','percent',0,false,false,'https://eur-lex.europa.eu/legal-content/EN/TXT/HTML/?uri=OJ%3AL%3A2020%3A361%3AFULL',DATE '2026-11-28','EU tariff 3303 00 10: Free',0,'migration 017'),
  ('DE','MwSt. 19%','tax','percent',19,true,true,'https://www.bundesfinanzministerium.de/Content/DE/Glossareintraege/U/umsatzsteuer.html?view=renderHelp',DATE '2026-11-28','',1,'migration 017')
) AS v(country, name, kind, method, value, compound, on_delivery, source_url, checked_on, note, sort, updated_by)
WHERE NOT EXISTS (SELECT 1 FROM country_charges);

-- US: state sales tax by state (owner request), from each state's own tax department,
-- checked 2026-11-28. State rate only: local / county taxes are not included.
-- Alaska, Delaware, Montana, New Hampshire and Oregon have no statewide sales tax.
INSERT INTO country_charges (country, region, name, kind, method, value, compound, on_delivery, source_url, checked_on, note, sort, updated_by)
SELECT * FROM (VALUES
  ('US','AL','Sales tax Alabama 4%','tax','percent',4,false,false,'https://www.revenue.alabama.gov/sales-use/state-sales-use-tax-rates/',DATE '2026-11-28','State rate only; local / county taxes not included',10,'migration 017'),
  ('US','AZ','Sales tax Arizona 5.6%','tax','percent',5.6,false,false,'https://azdor.gov/sites/default/files/document/TPT_RATETABLE_10012026.pdf',DATE '2026-11-28','State rate only; local / county taxes not included. Transaction privilege tax, state portion',11,'migration 017'),
  ('US','AR','Sales tax Arkansas 6.5%','tax','percent',6.5,false,false,'https://www.dfa.arkansas.gov/office/taxes/excise-tax-administration/sales-use-tax/sales-use-tax-rates/state-sales-use-tax-rates/',DATE '2026-11-28','State rate only; local / county taxes not included',12,'migration 017'),
  ('US','CA','Sales tax California 7.25%','tax','percent',7.25,false,false,'https://cdtfa.ca.gov/taxes-and-fees/know-your-rate.htm',DATE '2026-11-28','State rate only; local / county taxes not included. Statewide base rate',13,'migration 017'),
  ('US','CO','Sales tax Colorado 2.9%','tax','percent',2.9,false,false,'https://tax.colorado.gov/sales-tax-guide',DATE '2026-11-28','State rate only; local / county taxes not included',14,'migration 017'),
  ('US','CT','Sales tax Connecticut 6.35%','tax','percent',6.35,false,false,'https://portal.ct.gov/drs/sales-tax/tax-information',DATE '2026-11-28','State rate only; local / county taxes not included. No local sales tax',15,'migration 017'),
  ('US','DC','Sales tax District of Columbia 6%','tax','percent',6,false,false,'https://otr.cfo.dc.gov/page/sales-tax-tdi-faqs',DATE '2026-11-28','State rate only; local / county taxes not included',16,'migration 017'),
  ('US','FL','Sales tax Florida 6%','tax','percent',6,false,false,'https://floridarevenue.com/taxes/taxesfees/Pages/sales_tax.aspx',DATE '2026-11-28','State rate only; local / county taxes not included',17,'migration 017'),
  ('US','GA','Sales tax Georgia 4%','tax','percent',4,false,false,'https://dor.georgia.gov/taxes/business-taxes/sales-use-tax/tax-rates',DATE '2026-11-28','State rate only; local / county taxes not included',18,'migration 017'),
  ('US','HI','Sales tax Hawaii 4%','tax','percent',4,false,false,'https://tax.hawaii.gov/geninfo/get/',DATE '2026-11-28','State rate only; local / county taxes not included. General excise tax; county surcharges up to 0.5% not included',19,'migration 017'),
  ('US','ID','Sales tax Idaho 6%','tax','percent',6,false,false,'https://tax.idaho.gov/taxes/sales-use/online-guide/',DATE '2026-11-28','State rate only; local / county taxes not included',20,'migration 017'),
  ('US','IL','Sales tax Illinois 6.25%','tax','percent',6.25,false,false,'https://tax.illinois.gov/questionsandanswers/answer.139.html',DATE '2026-11-28','State rate only; local / county taxes not included',21,'migration 017'),
  ('US','IN','Sales tax Indiana 7%','tax','percent',7,false,false,'https://www.in.gov/dor/i-am-a/business-corp/business-faq/',DATE '2026-11-28','State rate only; local / county taxes not included. No local sales tax',22,'migration 017'),
  ('US','IA','Sales tax Iowa 6%','tax','percent',6,false,false,'https://revenue.iowa.gov/taxes/tax-guidance/sales-use-excise-tax/sales-use-tax-guide',DATE '2026-11-28','State rate only; local / county taxes not included',23,'migration 017'),
  ('US','KS','Sales tax Kansas 6.5%','tax','percent',6.5,false,false,'https://www.ksrevenue.gov/bustaxtypessales.html',DATE '2026-11-28','State rate only; local / county taxes not included',24,'migration 017'),
  ('US','KY','Sales tax Kentucky 6%','tax','percent',6,false,false,'https://revenue.ky.gov/Business/Sales-Use-Tax/Pages/default.aspx',DATE '2026-11-28','State rate only; local / county taxes not included. No local sales tax',25,'migration 017'),
  ('US','LA','Sales tax Louisiana 5%','tax','percent',5,false,false,'https://revenue.louisiana.gov/tax-education-and-faqs/faqs/sales-tax-reform/what-is-the-state-sales-tax-rate/',DATE '2026-11-28','State rate only; local / county taxes not included. 5% from 1 Jan 2025',26,'migration 017'),
  ('US','ME','Sales tax Maine 5.5%','tax','percent',5.5,false,false,'https://www.maine.gov/revenue/taxes/sales-use-service-provider-tax/rates-due-dates',DATE '2026-11-28','State rate only; local / county taxes not included',27,'migration 017'),
  ('US','MD','Sales tax Maryland 6%','tax','percent',6,false,false,'https://www.marylandtaxes.gov/business/sales-use/',DATE '2026-11-28','State rate only; local / county taxes not included. No local sales tax',28,'migration 017'),
  ('US','MA','Sales tax Massachusetts 6.25%','tax','percent',6.25,false,false,'https://www.mass.gov/guides/sales-and-use-tax',DATE '2026-11-28','State rate only; local / county taxes not included',29,'migration 017'),
  ('US','MI','Sales tax Michigan 6%','tax','percent',6,false,false,'https://www.michigan.gov/taxes/business-taxes/sales-use-tax',DATE '2026-11-28','State rate only; local / county taxes not included. No local sales tax',30,'migration 017'),
  ('US','MN','Sales tax Minnesota 6.875%','tax','percent',6.875,false,false,'https://www.revenue.state.mn.us/guide/taxes-and-rates',DATE '2026-11-28','State rate only; local / county taxes not included',31,'migration 017'),
  ('US','MS','Sales tax Mississippi 7%','tax','percent',7,false,false,'https://www.dor.ms.gov/business/sales-use-tax/mississippi-sales-and-use-taxes',DATE '2026-11-28','State rate only; local / county taxes not included',32,'migration 017'),
  ('US','MO','Sales tax Missouri 4.225%','tax','percent',4.225,false,false,'https://dor.mo.gov/taxation/business/tax-types/sales-use/',DATE '2026-11-28','State rate only; local / county taxes not included',33,'migration 017'),
  ('US','NE','Sales tax Nebraska 5.5%','tax','percent',5.5,false,false,'https://revenue.nebraska.gov/businesses/nebraska-sales-and-use-tax',DATE '2026-11-28','State rate only; local / county taxes not included',34,'migration 017'),
  ('US','NV','Sales tax Nevada 6.85%','tax','percent',6.85,false,false,'https://tax.nv.gov/tax-types/sales-tax-use-tax/',DATE '2026-11-28','State rate only; local / county taxes not included. Statewide base rate',35,'migration 017'),
  ('US','NJ','Sales tax New Jersey 6.625%','tax','percent',6.625,false,false,'https://www.nj.gov/treasury/taxation/salestax.shtml',DATE '2026-11-28','State rate only; local / county taxes not included',36,'migration 017'),
  ('US','NM','Sales tax New Mexico 4.875%','tax','percent',4.875,false,false,'https://www.tax.newmexico.gov/businesses/gross-receipts-overview/',DATE '2026-11-28','State rate only; local / county taxes not included. Gross receipts tax, state portion',37,'migration 017'),
  ('US','NY','Sales tax New York 4%','tax','percent',4,false,false,'https://www.tax.ny.gov/bus/st/rates.htm',DATE '2026-11-28','State rate only; local / county taxes not included',38,'migration 017'),
  ('US','NC','Sales tax North Carolina 4.75%','tax','percent',4.75,false,false,'https://www.ncdor.gov/taxes-forms/sales-and-use-tax/sales-and-use-tax-rates/current-sales-and-use-tax-rates',DATE '2026-11-28','State rate only; local / county taxes not included',39,'migration 017'),
  ('US','ND','Sales tax North Dakota 5%','tax','percent',5,false,false,'https://www.tax.nd.gov/sales-and-use-tax',DATE '2026-11-28','State rate only; local / county taxes not included',40,'migration 017'),
  ('US','OH','Sales tax Ohio 5.75%','tax','percent',5.75,false,false,'https://tax.ohio.gov/business/sales-and-use-tax',DATE '2026-11-28','State rate only; local / county taxes not included',41,'migration 017'),
  ('US','OK','Sales tax Oklahoma 4.5%','tax','percent',4.5,false,false,'https://oklahoma.gov/tax/businesses/sales-use-tax.html',DATE '2026-11-28','State rate only; local / county taxes not included',42,'migration 017'),
  ('US','PA','Sales tax Pennsylvania 6%','tax','percent',6,false,false,'https://www.pa.gov/agencies/revenue/resources/tax-rates',DATE '2026-11-28','State rate only; local / county taxes not included',43,'migration 017'),
  ('US','RI','Sales tax Rhode Island 7%','tax','percent',7,false,false,'https://tax.ri.gov/tax-sections/sales-excise-taxes/sales-use-tax',DATE '2026-11-28','State rate only; local / county taxes not included. No local sales tax',44,'migration 017'),
  ('US','SC','Sales tax South Carolina 6%','tax','percent',6,false,false,'https://dor.sc.gov/sales-use-tax-index/sales-tax',DATE '2026-11-28','State rate only; local / county taxes not included',45,'migration 017'),
  ('US','SD','Sales tax South Dakota 4.2%','tax','percent',4.2,false,false,'https://dor.sd.gov/businesses/taxes/sales-use-tax/',DATE '2026-11-28','State rate only; local / county taxes not included',46,'migration 017'),
  ('US','TN','Sales tax Tennessee 7%','tax','percent',7,false,false,'https://www.tn.gov/revenue/taxes/sales-and-use-tax.html',DATE '2026-11-28','State rate only; local / county taxes not included',47,'migration 017'),
  ('US','TX','Sales tax Texas 6.25%','tax','percent',6.25,false,false,'https://comptroller.texas.gov/taxes/sales/',DATE '2026-11-28','State rate only; local / county taxes not included',48,'migration 017'),
  ('US','UT','Sales tax Utah 4.85%','tax','percent',4.85,false,false,'https://tax.utah.gov/forms-pubs/pub-25/',DATE '2026-11-28','State rate only; local / county taxes not included',49,'migration 017'),
  ('US','VT','Sales tax Vermont 6%','tax','percent',6,false,false,'https://tax.vermont.gov/business/sales-and-use-tax',DATE '2026-11-28','State rate only; local / county taxes not included',50,'migration 017'),
  ('US','VA','Sales tax Virginia 5.3%','tax','percent',5.3,false,false,'https://www.tax.virginia.gov/sites/default/files/taxforms/early-release/2026-individual/instructions/draft-2026-760-instructions-early-release.pdf',DATE '2026-11-28','State rate only; local / county taxes not included. 4.3% state + 1% local in every locality; regional extras not included',51,'migration 017'),
  ('US','WA','Sales tax Washington 6.5%','tax','percent',6.5,false,false,'https://dor.wa.gov/taxes-rates/retail-sales-tax',DATE '2026-11-28','State rate only; local / county taxes not included',52,'migration 017'),
  ('US','WV','Sales tax West Virginia 6%','tax','percent',6,false,false,'https://tax.wv.gov/Documents/Reports/TaxExpenditureStudy/ConsumersSalesAndServiceTaxAndUseTaxExpenditures.January.2025.pdf',DATE '2026-11-28','State rate only; local / county taxes not included',53,'migration 017'),
  ('US','WI','Sales tax Wisconsin 5%','tax','percent',5,false,false,'https://www.revenue.wi.gov/Pages/FAQS/pcs-taxrates.aspx',DATE '2026-11-28','State rate only; local / county taxes not included',54,'migration 017'),
  ('US','WY','Sales tax Wyoming 4%','tax','percent',4,false,false,'https://excise-tax-div.wyo.gov/salesuselodging-tax/tax-rates',DATE '2026-11-28','State rate only; local / county taxes not included',55,'migration 017'),
  ('US','PR','Sales tax Puerto Rico 10.5%','tax','percent',10.5,false,false,'https://hacienda.pr.gov/publicaciones/boletin-informativo-de-politica-contributiva-num-15-10',DATE '2026-11-28','State rate only; local / county taxes not included. IVU state portion; 1% municipal portion not included',56,'migration 017')
) AS v(country, region, name, kind, method, value, compound, on_delivery, source_url, checked_on, note, sort, updated_by)
WHERE NOT EXISTS (SELECT 1 FROM country_charges WHERE country = 'US' AND region <> '');
