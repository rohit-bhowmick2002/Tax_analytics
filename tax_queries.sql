-- ============================================================
-- GlobalCorp Multinational Corporation Dataset
-- ============================================================
-- DROP TABLE (if re-running)
-- ============================================================
DROP TABLE IF EXISTS fact_intercompany_txns;
DROP TABLE IF EXISTS fact_tax_filings;
DROP TABLE IF EXISTS fact_entity_pl;
DROP TABLE IF EXISTS dim_tax_treaties;
DROP TABLE IF EXISTS dim_entities;


-- ============================================================
-- TABLE 1: dim_entities
-- Master reference for all legal entities in the corporate group.
-- Self-referencing FK on parent_entity_id builds the ownership tree.
-- ============================================================
CREATE TABLE dim_entities (
    entity_id               VARCHAR(10)     NOT NULL,
    entity_name             VARCHAR(100)    NOT NULL,
    country_code            CHAR(2)         NOT NULL,
    country_name            VARCHAR(60)     NOT NULL,
    region                  VARCHAR(40)     NOT NULL,
    entity_type             VARCHAR(20)     NOT NULL,   -- 'Parent HQ' | 'Subsidiary' | 'Sub-Subsidiary'
    statutory_tax_rate_pct  DECIMAL(5,2)    NOT NULL,   -- Country-level corporate tax rate
    parent_entity_id        VARCHAR(10)     NULL,       -- NULL for the root HQ entity

    CONSTRAINT pk_dim_entities
        PRIMARY KEY (entity_id),

    CONSTRAINT fk_dim_entities_parent
        FOREIGN KEY (parent_entity_id)
        REFERENCES dim_entities (entity_id),

    CONSTRAINT chk_entity_type
        CHECK (entity_type IN ('Parent HQ', 'Subsidiary', 'Sub-Subsidiary')),

    CONSTRAINT chk_statutory_rate
        CHECK (statutory_tax_rate_pct >= 0 AND statutory_tax_rate_pct <= 100)
);

CREATE INDEX idx_dim_entities_country  ON dim_entities (country_code);
CREATE INDEX idx_dim_entities_region   ON dim_entities (region);
CREATE INDEX idx_dim_entities_parent   ON dim_entities (parent_entity_id);


-- ============================================================
-- TABLE 2: dim_tax_treaties
-- Bilateral tax treaties between country pairs.
-- Joined to dim_entities via country_code at query time (no hard FK).
-- ============================================================
CREATE TABLE dim_tax_treaties (
    country_code_1                      CHAR(2)         NOT NULL,
    country_code_2                      CHAR(2)         NOT NULL,
    treaty_name                         VARCHAR(40)     NOT NULL,
    effective_year                      SMALLINT        NOT NULL,
    withholding_rate_dividends_pct      DECIMAL(5,2)    NOT NULL DEFAULT 0,
    withholding_rate_interest_pct       DECIMAL(5,2)    NOT NULL DEFAULT 0,
    withholding_rate_royalties_pct      DECIMAL(5,2)    NOT NULL DEFAULT 0,
    status                              VARCHAR(10)     NOT NULL DEFAULT 'Active',

    CONSTRAINT pk_dim_tax_treaties
        PRIMARY KEY (country_code_1, country_code_2),

    CONSTRAINT chk_treaty_country_order
        CHECK (country_code_1 < country_code_2),       -- Enforce canonical ordering (alphabetical)

    CONSTRAINT chk_treaty_status
        CHECK (status IN ('Active', 'Suspended', 'Terminated')),

    CONSTRAINT chk_wht_dividends
        CHECK (withholding_rate_dividends_pct >= 0 AND withholding_rate_dividends_pct <= 100),

    CONSTRAINT chk_wht_interest
        CHECK (withholding_rate_interest_pct >= 0 AND withholding_rate_interest_pct <= 100),

    CONSTRAINT chk_wht_royalties
        CHECK (withholding_rate_royalties_pct >= 0 AND withholding_rate_royalties_pct <= 100)
);

CREATE INDEX idx_treaties_c1 ON dim_tax_treaties (country_code_1);
CREATE INDEX idx_treaties_c2 ON dim_tax_treaties (country_code_2);


-- ============================================================
-- TABLE 3: fact_entity_pl
-- Annual P&L per legal entity.
-- One row per (entity_id, fiscal_year).
-- Effective tax rate analysis and CbCR queries run off this table.
-- ============================================================
CREATE TABLE fact_entity_pl (
    entity_id               VARCHAR(10)     NOT NULL,
    country_name            VARCHAR(60)     NOT NULL,
    region                  VARCHAR(40)     NOT NULL,
    fiscal_year             SMALLINT        NOT NULL,
    revenue_usd             DECIMAL(18,2)   NOT NULL DEFAULT 0,
    cogs_usd                DECIMAL(18,2)   NOT NULL DEFAULT 0,   -- Cost of goods sold
    opex_usd                DECIMAL(18,2)   NOT NULL DEFAULT 0,   -- Operating expenses
    ebit_usd                DECIMAL(18,2)   NOT NULL DEFAULT 0,   -- Earnings before interest & tax
    interest_expense_usd    DECIMAL(18,2)   NOT NULL DEFAULT 0,
    ebt_usd                 DECIMAL(18,2)   NOT NULL DEFAULT 0,   -- Earnings before tax
    tax_provision_usd       DECIMAL(18,2)   NOT NULL DEFAULT 0,
    net_income_usd          DECIMAL(18,2)   NOT NULL DEFAULT 0,
    statutory_rate_pct      DECIMAL(5,2)    NOT NULL DEFAULT 0,
    effective_rate_pct      DECIMAL(5,2)    NOT NULL DEFAULT 0,   -- Actual tax paid / EBT
    headcount               INTEGER         NOT NULL DEFAULT 0,
    total_assets_usd        DECIMAL(18,2)   NOT NULL DEFAULT 0,

    CONSTRAINT pk_fact_entity_pl
        PRIMARY KEY (entity_id, fiscal_year),

    CONSTRAINT fk_fact_pl_entity
        FOREIGN KEY (entity_id)
        REFERENCES dim_entities (entity_id),

    CONSTRAINT chk_pl_fiscal_year
        CHECK (fiscal_year BETWEEN 2000 AND 2100),

    CONSTRAINT chk_pl_revenue
        CHECK (revenue_usd >= 0),

    CONSTRAINT chk_pl_headcount
        CHECK (headcount >= 0),

    CONSTRAINT chk_effective_rate
        CHECK (effective_rate_pct >= 0 AND effective_rate_pct <= 100)
);

CREATE INDEX idx_fact_pl_year    ON fact_entity_pl (fiscal_year);
CREATE INDEX idx_fact_pl_region  ON fact_entity_pl (region);
CREATE INDEX idx_fact_pl_country ON fact_entity_pl (country_name);


-- ============================================================
-- TABLE 4: fact_tax_filings
-- One row per (entity, fiscal_year) filing.
-- Drives compliance, late-filing penalties, and audit risk queries.
-- ============================================================
CREATE TABLE fact_tax_filings (
    filing_id               VARCHAR(10)     NOT NULL,
    entity_id               VARCHAR(10)     NOT NULL,
    country_name            VARCHAR(60)     NOT NULL,
    fiscal_year             SMALLINT        NOT NULL,
    filing_due_date         DATE            NOT NULL,
    filing_actual_date      DATE            NOT NULL,
    is_late                 CHAR(1)         NOT NULL DEFAULT 'N',
    late_penalty_usd        DECIMAL(12,2)   NOT NULL DEFAULT 0,
    filing_status           VARCHAR(15)     NOT NULL,  -- Filed | Amended | Pending | Under Audit
    audit_risk_score        VARCHAR(6)      NOT NULL,  -- Low | Medium | High

    CONSTRAINT pk_fact_tax_filings
        PRIMARY KEY (filing_id),

    CONSTRAINT uq_filing_entity_year
        UNIQUE (entity_id, fiscal_year),

    CONSTRAINT fk_filing_entity
        FOREIGN KEY (entity_id)
        REFERENCES dim_entities (entity_id),

    CONSTRAINT chk_is_late
        CHECK (is_late IN ('Y', 'N')),

    CONSTRAINT chk_late_penalty
        CHECK (late_penalty_usd >= 0),

    CONSTRAINT chk_filing_status
        CHECK (filing_status IN ('Filed', 'Amended', 'Pending', 'Under Audit')),

    CONSTRAINT chk_audit_risk
        CHECK (audit_risk_score IN ('Low', 'Medium', 'High'))
);

CREATE INDEX idx_filings_entity  ON fact_tax_filings (entity_id);
CREATE INDEX idx_filings_year    ON fact_tax_filings (fiscal_year);
CREATE INDEX idx_filings_status  ON fact_tax_filings (filing_status);
CREATE INDEX idx_filings_risk    ON fact_tax_filings (audit_risk_score);


-- ============================================================
-- TABLE 5: fact_intercompany_txns
-- Every intercompany transaction between two group entities.
-- Core table for transfer pricing risk and profit shifting analysis.
-- ============================================================
CREATE TABLE fact_intercompany_txns (
    txn_id                          VARCHAR(12)     NOT NULL,
    source_entity_id                VARCHAR(10)     NOT NULL,   -- Paying / sending entity
    target_entity_id                VARCHAR(10)     NOT NULL,   -- Receiving entity
    txn_type                        VARCHAR(40)     NOT NULL,
    txn_date                        DATE            NOT NULL,
    fiscal_year                     SMALLINT        NOT NULL,
    fiscal_month                    SMALLINT        NOT NULL,
    currency                        CHAR(3)         NOT NULL,
    amount_local                    DECIMAL(18,2)   NOT NULL,   -- In transaction currency
    amount_usd                      DECIMAL(18,2)   NOT NULL,   -- Converted to USD
    arms_length_price_usd           DECIMAL(18,2)   NOT NULL,   -- OECD-comparable market price
    transfer_price_variance_usd     DECIMAL(18,2)   NOT NULL,   -- amount_usd - arms_length_price_usd
    is_flagged                      CHAR(1)         NOT NULL DEFAULT 'N',  -- Y if |variance| > 15%
    pricing_method                  VARCHAR(20)     NOT NULL,

    CONSTRAINT pk_fact_txns
        PRIMARY KEY (txn_id),

    CONSTRAINT fk_txns_source
        FOREIGN KEY (source_entity_id)
        REFERENCES dim_entities (entity_id),

    CONSTRAINT fk_txns_target
        FOREIGN KEY (target_entity_id)
        REFERENCES dim_entities (entity_id),

    CONSTRAINT chk_txns_not_self
        CHECK (source_entity_id <> target_entity_id),

    CONSTRAINT chk_txn_type CHECK (txn_type IN (
        'Royalty Payment', 'Management Fee', 'Intercompany Loan Interest',
        'Transfer of IP', 'Sale of Goods', 'Service Fee',
        'License Fee', 'Dividend', 'Capital Injection'
    )),

    CONSTRAINT chk_fiscal_month
        CHECK (fiscal_month BETWEEN 1 AND 12),

    CONSTRAINT chk_amount_local
        CHECK (amount_local > 0),

    CONSTRAINT chk_amount_usd
        CHECK (amount_usd > 0),

    CONSTRAINT chk_is_flagged
        CHECK (is_flagged IN ('Y', 'N')),

    CONSTRAINT chk_pricing_method CHECK (pricing_method IN (
        'OECD Guidelines', 'CUP Method', 'TNMM',
        'Cost Plus', 'Resale Price'
    ))
);

CREATE INDEX idx_txns_source      ON fact_intercompany_txns (source_entity_id);
CREATE INDEX idx_txns_target      ON fact_intercompany_txns (target_entity_id);
CREATE INDEX idx_txns_year        ON fact_intercompany_txns (fiscal_year);
CREATE INDEX idx_txns_type        ON fact_intercompany_txns (txn_type);
CREATE INDEX idx_txns_flagged     ON fact_intercompany_txns (is_flagged);
CREATE INDEX idx_txns_date        ON fact_intercompany_txns (txn_date);








SELECT 'dim_entities'           AS tbl, COUNT(*) AS rows FROM dim_entities

SELECT 'dim_tax_treaties',                COUNT(*) FROM dim_tax_treaties

SELECT 'fact_entity_pl',                  COUNT(*) FROM fact_entity_pl

SELECT 'fact_tax_filings',                COUNT(*) FROM fact_tax_filings

SELECT 'fact_intercompany_txns',          COUNT(*) FROM fact_intercompany_txns;





-- ============================================================
-- SECTION 1: BASIC EXPLORATION
-- ============================================================

-- 1.1 Entity overview by region and type
SELECT region, entity_type, COUNT(*) AS entity_count,
       ROUND(AVG(statutory_tax_rate_pct), 2) AS avg_statutory_rate
FROM dim_entities
GROUP BY region, entity_type
ORDER BY region, entity_type;


-- 1.2 Total intercompany flow by transaction type
SELECT txn_type,
       COUNT(*) AS txn_count,
       ROUND(SUM(amount_usd), 0) AS total_usd,
       ROUND(AVG(amount_usd), 0) AS avg_usd
FROM fact_intercompany_txns
GROUP BY txn_type
ORDER BY total_usd DESC;


-- 1.3 Flagged vs non-flagged transactions summary
SELECT is_flagged,
       COUNT(*) AS count,
       ROUND(SUM(amount_usd), 0) AS total_usd,
       ROUND(AVG(ABS(transfer_price_variance_usd)), 0) AS avg_abs_variance
FROM fact_intercompany_txns
GROUP BY is_flagged;


-- ============================================================
-- SECTION 2: TRANSFER PRICING RISK ANALYSIS
-- ============================================================

-- 2.1 Top 20 highest-risk flagged transactions
SELECT t.txn_id, t.txn_date, t.txn_type,
       s.entity_name AS source_entity,  s.country_name AS source_country,
       g.entity_name AS target_entity,  g.country_name AS target_country,
       t.amount_usd, t.arms_length_price_usd,
       t.transfer_price_variance_usd,
       ROUND(ABS(t.transfer_price_variance_usd) / t.arms_length_price_usd * 100, 2) AS variance_pct,
       t.pricing_method
FROM fact_intercompany_txns t
JOIN dim_entities s ON t.source_entity_id = s.entity_id
JOIN dim_entities g ON t.target_entity_id = g.entity_id
WHERE t.is_flagged = 'Y'
ORDER BY ABS(t.transfer_price_variance_usd) DESC
LIMIT 20;


-- 2.2 Profit shifting detection: flows from high-tax to low-tax jurisdictions
SELECT s.country_name AS source_country,
       s.statutory_tax_rate_pct AS source_rate,
       g.country_name AS target_country,
       g.statutory_tax_rate_pct AS target_rate,
       (s.statutory_tax_rate_pct - g.statutory_tax_rate_pct) AS rate_differential,
       COUNT(*) AS txn_count,
       ROUND(SUM(t.amount_usd) / 1e6, 2) AS total_flow_usd_m,
       COUNT(CASE WHEN t.is_flagged = 'Y' THEN 1 END) AS flagged_count
FROM fact_intercompany_txns t
JOIN dim_entities s ON t.source_entity_id = s.entity_id
JOIN dim_entities g ON t.target_entity_id = g.entity_id
WHERE (s.statutory_tax_rate_pct - g.statutory_tax_rate_pct) >= 10
GROUP BY s.country_name, s.statutory_tax_rate_pct,
         g.country_name, g.statutory_tax_rate_pct
HAVING SUM(t.amount_usd) > 500000
ORDER BY total_flow_usd_m DESC;


-- 2.3 Transfer pricing variance by pricing method (which method has most disputes?)
SELECT pricing_method,
       COUNT(*) AS txn_count,
       COUNT(CASE WHEN is_flagged = 'Y' THEN 1 END) AS flagged_count,
       ROUND(COUNT(CASE WHEN is_flagged = 'Y' THEN 1 END) * 100.0 / COUNT(*), 1) AS flag_rate_pct,
       ROUND(AVG(ABS(transfer_price_variance_usd)), 0) AS avg_abs_variance_usd
FROM fact_intercompany_txns
GROUP BY pricing_method
ORDER BY flag_rate_pct DESC;


-- 2.4 Entity-level cumulative transfer price exposure (Window function)
SELECT entity_id, country_name, fiscal_year, txn_type,
       ROUND(SUM(ABS(transfer_price_variance_usd)) OVER (
           PARTITION BY entity_id ORDER BY fiscal_year
           ROWS BETWEEN UNBOUNDED PRECEDING AND CURRENT ROW
       ), 0) AS cumulative_variance_usd
FROM (
    SELECT t.source_entity_id AS entity_id,
           s.country_name, t.fiscal_year, t.txn_type,
           t.transfer_price_variance_usd
    FROM fact_intercompany_txns t
    JOIN dim_entities s ON t.source_entity_id = s.entity_id
) sub
ORDER BY entity_id, fiscal_year;


-- ============================================================
-- SECTION 3: EFFECTIVE TAX RATE (ETR) ANALYSIS
-- ============================================================

-- 3.1 ETR vs statutory rate gap — which entities have the biggest sheltering?
SELECT p.entity_id, p.country_name, p.region, p.fiscal_year,
       p.statutory_rate_pct,
       p.effective_rate_pct,
       ROUND(p.statutory_rate_pct - p.effective_rate_pct, 2) AS rate_gap,
       ROUND(p.ebt_usd / 1e6, 2) AS ebt_usd_m,
       ROUND(p.tax_provision_usd / 1e6, 2) AS tax_provision_usd_m
FROM fact_entity_pl p
WHERE p.ebt_usd > 0
ORDER BY rate_gap DESC
LIMIT 20;


-- 3.2 Weighted average ETR by region (revenue-weighted)
SELECT region, fiscal_year,
       ROUND(SUM(tax_provision_usd) / NULLIF(SUM(CASE WHEN ebt_usd > 0 THEN ebt_usd ELSE 0 END), 0) * 100, 2) AS weighted_avg_etr,
       ROUND(SUM(revenue_usd) / 1e9, 2) AS total_revenue_bn,
       ROUND(SUM(tax_provision_usd) / 1e6, 2) AS total_tax_m
FROM fact_entity_pl
GROUP BY region, fiscal_year
ORDER BY region, fiscal_year;


-- 3.3 Year-over-year ETR movement per entity
SELECT curr.entity_id, curr.country_name, curr.region,
       curr.fiscal_year,
       curr.effective_rate_pct AS etr_current,
       prev.effective_rate_pct AS etr_prior,
       ROUND(curr.effective_rate_pct - prev.effective_rate_pct, 2) AS etr_change
FROM fact_entity_pl curr
LEFT JOIN fact_entity_pl prev
    ON curr.entity_id = prev.entity_id
   AND curr.fiscal_year = prev.fiscal_year + 1
WHERE prev.entity_id IS NOT NULL
ORDER BY ABS(curr.effective_rate_pct - prev.effective_rate_pct) DESC;


-- 3.4 Pillar Two GloBE analysis: entities below 15% minimum rate
SELECT p.entity_id, p.country_name, p.region, p.fiscal_year,
       p.effective_rate_pct,
       15 - p.effective_rate_pct AS top_up_rate_needed,
       ROUND(p.ebt_usd * (15 - p.effective_rate_pct) / 100, 0) AS estimated_top_up_tax_usd
FROM fact_entity_pl p
WHERE p.effective_rate_pct < 15 AND p.ebt_usd > 0
ORDER BY top_up_rate_needed DESC;


-- ============================================================
-- SECTION 4: COUNTRY-BY-COUNTRY REPORTING (CbCR)
-- ============================================================

-- 4.1 CbCR Summary: Revenue, profit, tax, employees, assets per country (2023)
SELECT p.country_name,
       COUNT(DISTINCT p.entity_id) AS entity_count,
       ROUND(SUM(p.revenue_usd) / 1e6, 2) AS revenue_usd_m,
       ROUND(SUM(p.ebt_usd) / 1e6, 2) AS profit_before_tax_usd_m,
       ROUND(SUM(p.tax_provision_usd) / 1e6, 2) AS tax_paid_usd_m,
       SUM(p.headcount) AS total_employees,
       ROUND(SUM(p.total_assets_usd) / 1e6, 2) AS total_assets_usd_m,
       ROUND(SUM(p.revenue_usd) / NULLIF(SUM(p.headcount), 0), 0) AS revenue_per_employee
FROM fact_entity_pl p
WHERE p.fiscal_year = 2023
GROUP BY p.country_name
ORDER BY revenue_usd_m DESC;


-- 4.2 Profit allocation vs substance (BEPS misalignment check)
-- Flags countries where profit share >> headcount share (possible BEPS risk)
WITH totals AS (
    SELECT SUM(ebt_usd) AS total_profit,
           SUM(headcount) AS total_headcount,
           SUM(revenue_usd) AS total_revenue
    FROM fact_entity_pl WHERE fiscal_year = 2023
)
SELECT p.country_name,
       ROUND(SUM(p.ebt_usd) / t.total_profit * 100, 2) AS profit_share_pct,
       ROUND(SUM(p.headcount) * 100.0 / t.total_headcount, 2) AS headcount_share_pct,
       ROUND(SUM(p.revenue_usd) / t.total_revenue * 100, 2) AS revenue_share_pct,
       ROUND(SUM(p.ebt_usd) / t.total_profit * 100
             - SUM(p.headcount) * 100.0 / t.total_headcount, 2) AS misalignment_score
FROM fact_entity_pl p, totals t
WHERE p.fiscal_year = 2023 AND p.ebt_usd > 0
GROUP BY p.country_name, t.total_profit, t.total_headcount, t.total_revenue
ORDER BY misalignment_score DESC;


-- ============================================================
-- SECTION 5: WITHHOLDING TAX & TREATY OPTIMIZATION
-- ============================================================

-- 5.1 Withholding tax exposure on royalties (no treaty vs treaty rate)
SELECT t.txn_id, t.txn_date,
       s.country_name AS payer_country, s.country_code AS payer_cc,
       g.country_name AS payee_country, g.country_code AS payee_cc,
       t.amount_usd,
       COALESCE(tr.withholding_rate_royalties_pct, 30) AS treaty_wht_rate,
       30 AS default_wht_rate,
       ROUND(t.amount_usd * 30 / 100, 0) AS wht_without_treaty,
       ROUND(t.amount_usd * COALESCE(tr.withholding_rate_royalties_pct, 30) / 100, 0) AS wht_with_treaty,
       ROUND(t.amount_usd * (30 - COALESCE(tr.withholding_rate_royalties_pct, 30)) / 100, 0) AS treaty_saving_usd
FROM fact_intercompany_txns t
JOIN dim_entities s ON t.source_entity_id = s.entity_id
JOIN dim_entities g ON t.target_entity_id = g.entity_id
LEFT JOIN dim_tax_treaties tr
    ON (tr.country_code_1 = s.country_code AND tr.country_code_2 = g.country_code)
    OR (tr.country_code_1 = g.country_code AND tr.country_code_2 = s.country_code)
WHERE t.txn_type = 'Royalty Payment'
ORDER BY treaty_saving_usd DESC;


-- 5.2 Countries with no treaty coverage (highest withholding exposure)
SELECT DISTINCT e1.country_name AS country_a,
       e2.country_name AS country_b,
       'No Treaty' AS treaty_status
FROM dim_entities e1
CROSS JOIN dim_entities e2
WHERE e1.country_code <> e2.country_code
  AND NOT EXISTS (
    SELECT 1 FROM dim_tax_treaties tr
    WHERE (tr.country_code_1 = e1.country_code AND tr.country_code_2 = e2.country_code)
       OR (tr.country_code_1 = e2.country_code AND tr.country_code_2 = e1.country_code)
  )
ORDER BY country_a;


-- ============================================================
-- SECTION 6: TAX FILING COMPLIANCE & AUDIT RISK
-- ============================================================

-- 6.1 Late filing summary by country and year
SELECT f.country_name, f.fiscal_year,
       COUNT(*) AS total_filings,
       SUM(CASE WHEN f.is_late = 'Y' THEN 1 ELSE 0 END) AS late_filings,
       ROUND(SUM(CASE WHEN f.is_late = 'Y' THEN 1 ELSE 0 END) * 100.0 / COUNT(*), 1) AS late_pct,
       ROUND(SUM(f.late_penalty_usd), 0) AS total_penalties_usd
FROM fact_tax_filings f
GROUP BY f.country_name, f.fiscal_year
HAVING late_filings > 0
ORDER BY total_penalties_usd DESC;


-- 6.2 High audit-risk entities with large ETR gaps (compounded risk score)
SELECT e.entity_name, e.country_name, e.region,
       f.fiscal_year, f.audit_risk_score, f.filing_status,
       p.effective_rate_pct, p.statutory_rate_pct,
       ROUND(p.statutory_rate_pct - p.effective_rate_pct, 2) AS etr_gap,
       p.ebt_usd,
       CASE
           WHEN f.audit_risk_score = 'High' AND (p.statutory_rate_pct - p.effective_rate_pct) > 10 THEN 'CRITICAL'
           WHEN f.audit_risk_score = 'High' OR (p.statutory_rate_pct - p.effective_rate_pct) > 10 THEN 'HIGH'
           ELSE 'MEDIUM'
       END AS composite_risk_level
FROM fact_tax_filings f
JOIN dim_entities e ON f.entity_id = e.entity_id
JOIN fact_entity_pl p ON f.entity_id = p.entity_id AND f.fiscal_year = p.fiscal_year
WHERE f.audit_risk_score IN ('High', 'Medium')
ORDER BY composite_risk_level, etr_gap DESC;


-- 6.3 Entities currently under audit with open intercompany exposure
SELECT DISTINCT e.entity_name, e.country_name,
       f.fiscal_year, f.filing_status,
       COUNT(t.txn_id) AS open_interco_txns,
       ROUND(SUM(t.amount_usd) / 1e6, 2) AS total_interco_exposure_usd_m,
       COUNT(CASE WHEN t.is_flagged = 'Y' THEN 1 END) AS flagged_txns
FROM fact_tax_filings f
JOIN dim_entities e ON f.entity_id = e.entity_id
JOIN fact_intercompany_txns t
    ON (t.source_entity_id = e.entity_id OR t.target_entity_id = e.entity_id)
    AND t.fiscal_year = f.fiscal_year
WHERE f.filing_status = 'Under Audit'
GROUP BY e.entity_name, e.country_name, f.fiscal_year, f.filing_status
ORDER BY total_interco_exposure_usd_m DESC;


-- ============================================================
-- SECTION 7: ADVANCED WINDOW FUNCTIONS & ANALYTICS
-- ============================================================

-- 7.1 Rank entities by profit per employee within each region (RANK + PARTITION)
SELECT entity_id, country_name, region, fiscal_year,
       ebt_usd, headcount,
       ROUND(ebt_usd / NULLIF(headcount, 0), 0) AS profit_per_employee,
       RANK() OVER (PARTITION BY region, fiscal_year
                    ORDER BY ebt_usd / NULLIF(headcount, 0) DESC) AS rank_in_region
FROM fact_entity_pl
WHERE fiscal_year = 2023 AND ebt_usd > 0
ORDER BY region, rank_in_region;


-- 7.2 Rolling 4-year average ETR per entity (smoothed trend)
SELECT entity_id, country_name, fiscal_year, effective_rate_pct,
       ROUND(AVG(effective_rate_pct) OVER (
           PARTITION BY entity_id
           ORDER BY fiscal_year
           ROWS BETWEEN 3 PRECEDING AND CURRENT ROW
       ), 2) AS rolling_4yr_avg_etr,
       ROUND(effective_rate_pct - AVG(effective_rate_pct) OVER (
           PARTITION BY entity_id
           ORDER BY fiscal_year
           ROWS BETWEEN 3 PRECEDING AND CURRENT ROW
       ), 2) AS deviation_from_rolling_avg
FROM fact_entity_pl
ORDER BY entity_id, fiscal_year;


-- 7.3 NTILE: bucket entities into quartiles by tax burden
SELECT entity_id, country_name, fiscal_year,
       tax_provision_usd,
       NTILE(4) OVER (PARTITION BY fiscal_year ORDER BY tax_provision_usd) AS tax_burden_quartile,
       PERCENT_RANK() OVER (PARTITION BY fiscal_year ORDER BY tax_provision_usd) AS percentile_rank
FROM fact_entity_pl
WHERE fiscal_year = 2023
ORDER BY tax_burden_quartile, tax_provision_usd DESC;


-- 7.4 Lead/Lag: detect sudden ETR spikes year-over-year
SELECT entity_id, country_name, fiscal_year, effective_rate_pct,
       LAG(effective_rate_pct, 1) OVER (PARTITION BY entity_id ORDER BY fiscal_year) AS prior_year_etr,
       LEAD(effective_rate_pct, 1) OVER (PARTITION BY entity_id ORDER BY fiscal_year) AS next_year_etr,
       ROUND(effective_rate_pct
           - LAG(effective_rate_pct, 1) OVER (PARTITION BY entity_id ORDER BY fiscal_year), 2) AS yoy_etr_change
FROM fact_entity_pl
ORDER BY ABS(effective_rate_pct - LAG(effective_rate_pct, 1) OVER (PARTITION BY entity_id ORDER BY fiscal_year)) DESC
LIMIT 20;


-- ============================================================
-- SECTION 8: CTEs & RECURSIVE QUERIES
-- ============================================================

-- 8.1 Multi-step CTE: Identify entities with BOTH high ETR gap AND flagged transactions
WITH high_etr_gap AS (
    SELECT entity_id, country_name, fiscal_year,
           ROUND(statutory_rate_pct - effective_rate_pct, 2) AS etr_gap
    FROM fact_entity_pl
    WHERE (statutory_rate_pct - effective_rate_pct) > 8 AND ebt_usd > 0
),
flagged_entities AS (
    SELECT DISTINCT source_entity_id AS entity_id,
           fiscal_year,
           COUNT(*) AS flagged_count,
           ROUND(SUM(ABS(transfer_price_variance_usd)), 0) AS total_variance
    FROM fact_intercompany_txns
    WHERE is_flagged = 'Y'
    GROUP BY source_entity_id, fiscal_year
)
SELECT g.entity_id, g.country_name, g.fiscal_year,
       g.etr_gap, f.flagged_count, f.total_variance,
       'HIGH RISK — ETR + TP flag' AS risk_label
FROM high_etr_gap g
JOIN flagged_entities f ON g.entity_id = f.entity_id AND g.fiscal_year = f.fiscal_year
ORDER BY g.etr_gap DESC;


-- 8.2 Recursive CTE: Walk the entity ownership chain from subsidiary to HQ
WITH RECURSIVE entity_chain AS (
    SELECT entity_id, entity_name, country_name, parent_entity_id, 0 AS depth
    FROM dim_entities
    WHERE parent_entity_id IS NULL   -- start at HQ

    UNION ALL

    SELECT e.entity_id, e.entity_name, e.country_name, e.parent_entity_id, ec.depth + 1
    FROM dim_entities e
    JOIN entity_chain ec ON e.parent_entity_id = ec.entity_id
)
SELECT depth,
       REPEAT('  ', depth) || entity_name AS indented_name,
       country_name, entity_id, parent_entity_id
FROM entity_chain
ORDER BY depth, entity_name;


-- 8.3 CTE pipeline: compute full tax efficiency score per entity
WITH revenue_rank AS (
    SELECT entity_id, fiscal_year,
           RANK() OVER (PARTITION BY fiscal_year ORDER BY revenue_usd DESC) AS rev_rank
    FROM fact_entity_pl
),
tax_efficiency AS (
    SELECT p.entity_id, p.country_name, p.fiscal_year,
           ROUND(p.tax_provision_usd / NULLIF(p.revenue_usd, 0) * 100, 2) AS tax_as_pct_revenue,
           ROUND(p.net_income_usd / NULLIF(p.revenue_usd, 0) * 100, 2) AS net_margin_pct
    FROM fact_entity_pl p
),
compliance_score AS (
    SELECT entity_id, fiscal_year,
           CASE filing_status
               WHEN 'Filed' THEN 100
               WHEN 'Amended' THEN 75
               WHEN 'Pending' THEN 50
               WHEN 'Under Audit' THEN 25
               ELSE 0
           END AS compliance_pts
    FROM fact_tax_filings
)
SELECT te.entity_id, te.country_name, te.fiscal_year,
       te.tax_as_pct_revenue, te.net_margin_pct,
       rr.rev_rank,
       cs.compliance_pts,
       ROUND((100 - te.tax_as_pct_revenue) * 0.4
           + te.net_margin_pct * 0.4
           + cs.compliance_pts * 0.002, 2) AS efficiency_score
FROM tax_efficiency te
JOIN revenue_rank rr ON te.entity_id = rr.entity_id AND te.fiscal_year = rr.fiscal_year
JOIN compliance_score cs ON te.entity_id = cs.entity_id AND te.fiscal_year = cs.fiscal_year
ORDER BY efficiency_score DESC;


-- ============================================================
-- SECTION 9: ANOMALY DETECTION
-- ============================================================

-- 9.1 Z-score anomaly detection on intercompany transaction amounts
WITH stats AS (
    SELECT txn_type,
           AVG(amount_usd) AS mean_amt,
           STDDEV(amount_usd) AS std_amt
    FROM fact_intercompany_txns
    GROUP BY txn_type
)
SELECT t.txn_id, t.txn_type, t.txn_date,
       t.amount_usd,
       ROUND(s.mean_amt, 0) AS type_mean,
       ROUND((t.amount_usd - s.mean_amt) / NULLIF(s.std_amt, 0), 2) AS z_score
FROM fact_intercompany_txns t
JOIN stats s ON t.txn_type = s.txn_type
WHERE ABS((t.amount_usd - s.mean_amt) / NULLIF(s.std_amt, 0)) > 2.5
ORDER BY ABS((t.amount_usd - s.mean_amt) / NULLIF(s.std_amt, 0)) DESC;


-- 9.2 Round-dollar transactions (often indicative of manual/estimated entries)
SELECT txn_id, txn_type, txn_date, source_entity_id, target_entity_id,
       amount_usd, amount_local, currency
FROM fact_intercompany_txns
WHERE amount_local = ROUND(amount_local, -3)  -- divisible by 1000
  AND amount_usd > 100000
ORDER BY amount_usd DESC;


-- 9.3 Entities with unusually low revenue but high profit (IP holding shell risk)
SELECT p.entity_id, p.country_name, p.region, p.fiscal_year,
       p.headcount,
       ROUND(p.revenue_usd / 1e6, 2) AS revenue_usd_m,
       ROUND(p.ebt_usd / 1e6, 2) AS profit_usd_m,
       ROUND(p.ebt_usd / NULLIF(p.revenue_usd, 0) * 100, 1) AS profit_margin_pct,
       e.entity_type
FROM fact_entity_pl p
JOIN dim_entities e ON p.entity_id = e.entity_id
WHERE p.headcount < 50
  AND (p.ebt_usd / NULLIF(p.revenue_usd, 0)) > 0.5
  AND p.revenue_usd > 5e6
ORDER BY profit_margin_pct DESC;


-- ============================================================
-- SECTION 10: SUBQUERIES & CORRELATED QUERIES
-- ============================================================

-- 10.1 Entities that pay MORE than the global average effective rate
SELECT entity_id, country_name, fiscal_year, effective_rate_pct,
       (SELECT ROUND(AVG(effective_rate_pct), 2)
        FROM fact_entity_pl p2 WHERE p2.fiscal_year = p1.fiscal_year) AS global_avg_etr,
       ROUND(effective_rate_pct -
           (SELECT AVG(effective_rate_pct) FROM fact_entity_pl p2
            WHERE p2.fiscal_year = p1.fiscal_year), 2) AS above_avg_by
FROM fact_entity_pl p1
WHERE effective_rate_pct > (
    SELECT AVG(effective_rate_pct) FROM fact_entity_pl p2
    WHERE p2.fiscal_year = p1.fiscal_year
)
ORDER BY above_avg_by DESC;


-- 10.2 Countries involved in the most flagged intercompany transactions
SELECT country_name,
       SUM(flagged_out + flagged_in) AS total_flagged_involvement,
       SUM(flagged_out) AS flagged_as_source,
       SUM(flagged_in) AS flagged_as_target
FROM (
    SELECT s.country_name,
           COUNT(CASE WHEN t.is_flagged='Y' THEN 1 END) AS flagged_out,
           0 AS flagged_in
    FROM fact_intercompany_txns t
    JOIN dim_entities s ON t.source_entity_id = s.entity_id
    GROUP BY s.country_name
    UNION ALL
    SELECT g.country_name,
           0 AS flagged_out,
           COUNT(CASE WHEN t.is_flagged='Y' THEN 1 END) AS flagged_in
    FROM fact_intercompany_txns t
    JOIN dim_entities g ON t.target_entity_id = g.entity_id
    GROUP BY g.country_name
) sub
GROUP BY country_name
ORDER BY total_flagged_involvement DESC;



-- ============================================================
-- SECTION 11: PIVOT AND CROSSTAB
-- ============================================================

--11.1  ETR pivot — countries as columns, years as rows
SELECT fiscal_year,
  ROUND(MAX(CASE WHEN country_name='United States'    THEN effective_rate_pct END),2) AS "US",
  ROUND(MAX(CASE WHEN country_name='Germany'          THEN effective_rate_pct END),2) AS "DE",
  ROUND(MAX(CASE WHEN country_name='Ireland'          THEN effective_rate_pct END),2) AS "IE",
  ROUND(MAX(CASE WHEN country_name='Singapore'        THEN effective_rate_pct END),2) AS "SG",
  ROUND(MAX(CASE WHEN country_name='Cayman Islands'   THEN effective_rate_pct END),2) AS "KY",
  ROUND(MAX(CASE WHEN country_name='Switzerland'      THEN effective_rate_pct END),2) AS "CH"
FROM fact_entity_pl
GROUP BY fiscal_year
ORDER BY fiscal_year;


-- 11.2  Transaction type vs fiscal year — flow matrix
SELECT txn_type,
  ROUND(SUM(CASE WHEN fiscal_year=2020 THEN amount_usd END)/1e6,2) AS "2020_M",
  ROUND(SUM(CASE WHEN fiscal_year=2021 THEN amount_usd END)/1e6,2) AS "2021_M",
  ROUND(SUM(CASE WHEN fiscal_year=2022 THEN amount_usd END)/1e6,2) AS "2022_M",
  ROUND(SUM(CASE WHEN fiscal_year=2023 THEN amount_usd END)/1e6,2) AS "2023_M",
  ROUND(SUM(amount_usd)/1e6,2)                                      AS total_M
FROM fact_intercompany_txns
GROUP BY txn_type
ORDER BY total_M DESC;


-- 11.3 Audit risk score distribution by region — pivot
SELECT region,
  COUNT(CASE WHEN audit_risk_score='High'   THEN 1 END) AS high_risk,
  COUNT(CASE WHEN audit_risk_score='Medium' THEN 1 END) AS medium_risk,
  COUNT(CASE WHEN audit_risk_score='Low'    THEN 1 END) AS low_risk,
  ROUND(
    COUNT(CASE WHEN audit_risk_score='High' THEN 1 END) * 100.0
    / COUNT(*), 1
  )                                                      AS high_risk_pct
FROM fact_tax_filings f
JOIN dim_entities e ON f.entity_id = e.entity_id
GROUP BY region
ORDER BY high_risk_pct DESC;


-- 11.4 Filing status heatmap — entity type vs year
SELECT e.entity_type, f.fiscal_year,
  COUNT(*)                                                   AS total,
  COUNT(CASE WHEN f.filing_status='Under Audit' THEN 1 END) AS under_audit,
  COUNT(CASE WHEN f.is_late='Y'                 THEN 1 END) AS late,
  ROUND(SUM(f.late_penalty_usd),0)                          AS total_penalties
FROM fact_tax_filings f
JOIN dim_entities e ON f.entity_id = e.entity_id
GROUP BY e.entity_type, f.fiscal_year
ORDER BY e.entity_type, f.fiscal_year;



-- ============================================================
-- SECTION 12: DATE AND STRING
-- ============================================================

-- 12.1 Days between due date and actual filing (late analysis)
SELECT f.filing_id, e.entity_name, e.country_name,
  f.fiscal_year,
  f.filing_due_date,
  f.filing_actual_date,
  f.filing_actual_date - f.filing_due_date        AS days_late,
  CASE
    WHEN f.filing_actual_date - f.filing_due_date <= 0  THEN 'On time'
    WHEN f.filing_actual_date - f.filing_due_date <= 30 THEN '1-30 days late'
    WHEN f.filing_actual_date - f.filing_due_date <= 90 THEN '31-90 days late'
    ELSE 'Over 90 days late'
  END                                              AS lateness_bucket,
  f.late_penalty_usd
FROM fact_tax_filings f
JOIN dim_entities e ON f.entity_id = e.entity_id
WHERE f.is_late = 'Y'
ORDER BY days_late DESC;


-- 12.2 Extract quarter and month name from transaction date
SELECT
  TO_CHAR(txn_date, 'YYYY')          AS year,
  'Q' || TO_CHAR(txn_date, 'Q')      AS quarter,
  TO_CHAR(txn_date, 'Month')         AS month_name,
  txn_type,
  COUNT(*)                           AS txn_count,
  ROUND(SUM(amount_usd)/1e6, 2)      AS total_usd_m
FROM fact_intercompany_txns
GROUP BY
  TO_CHAR(txn_date,'YYYY'),
  TO_CHAR(txn_date,'Q'),
  TO_CHAR(txn_date,'Month'),
  txn_type
ORDER BY year, quarter;


-- 12.3 Entity name cleaning — extract country from entity name
SELECT
  entity_id,
  entity_name,
  TRIM(REPLACE(REPLACE(entity_name,'GlobalCorp ',''),' Ltd',''))
                             AS short_name,
  UPPER(LEFT(country_name,2))
    || LPAD(CAST(ROW_NUMBER() OVER
      (PARTITION BY country_code ORDER BY entity_id) AS VARCHAR),2,'0')
                             AS entity_code,
  country_code,
  entity_type
FROM dim_entities
ORDER BY country_code, entity_id;


-- 12.4 Age of tax treaty in years + decade bucket
SELECT
  country_code_1, country_code_2, treaty_name,
  effective_year,
  2024 - effective_year                            AS treaty_age_years,
  CASE
    WHEN effective_year < 1980 THEN 'Pre-1980 (very old)'
    WHEN effective_year < 1990 THEN '1980s'
    WHEN effective_year < 2000 THEN '1990s'
    WHEN effective_year < 2010 THEN '2000s'
    ELSE '2010s+'
  END                                              AS treaty_era,
  withholding_rate_royalties_pct
FROM dim_tax_treaties
ORDER BY treaty_age_years DESC;


-- ============================================================
-- SECTION 13: PERFORMANCE
-- ============================================================

-- 13.1 EXISTS vs IN — check entities with any flagged transaction
SELECT e.entity_id, e.entity_name, e.country_name, e.region
FROM dim_entities e
WHERE EXISTS (
  SELECT 1
  FROM fact_intercompany_txns t
  WHERE t.source_entity_id = e.entity_id
    AND t.is_flagged = 'Y'
    AND t.fiscal_year = 2023
)
ORDER BY e.region, e.country_name;


-- 13.2 Materialised CTE to avoid recomputing tax totals
WITH totals AS MATERIALIZED (
  SELECT entity_id,
         SUM(tax_provision_usd)  AS total_tax,
         SUM(revenue_usd)        AS total_revenue,
         SUM(ebt_usd)            AS total_ebt
  FROM fact_entity_pl
  WHERE fiscal_year BETWEEN 2020 AND 2023
  GROUP BY entity_id
)
SELECT e.entity_name, e.country_name, e.region,
  t.total_tax, t.total_revenue,
  ROUND(t.total_tax / NULLIF(t.total_ebt,0) * 100, 2) AS four_yr_etr
FROM totals t
JOIN dim_entities e ON t.entity_id = e.entity_id
ORDER BY four_yr_etr;


-- 13.3 FILTER clause — cleaner conditional aggregation
SELECT e.country_name, e.region,
  COUNT(*)                                          AS total_txns,
  COUNT(*)  FILTER (WHERE t.is_flagged = 'Y')       AS flagged,
  SUM(t.amount_usd) FILTER (WHERE t.is_flagged='Y') AS flagged_usd,
  SUM(t.amount_usd) FILTER (WHERE t.txn_type='Royalty Payment')
                                                    AS royalty_usd,
  SUM(t.amount_usd) FILTER (WHERE t.txn_type='Management Fee')
                                                    AS mgmt_fee_usd
FROM fact_intercompany_txns t
JOIN dim_entities e ON t.source_entity_id = e.entity_id
GROUP BY e.country_name, e.region
ORDER BY flagged DESC;


-- 13.4 Partial index strategy for audit queries
CREATE INDEX IF NOT EXISTS idx_txns_flagged_only
  ON fact_intercompany_txns (source_entity_id, fiscal_year, amount_usd)
  WHERE is_flagged = 'Y';

CREATE INDEX IF NOT EXISTS idx_filings_high_risk
  ON fact_tax_filings (entity_id, fiscal_year, late_penalty_usd)
  WHERE audit_risk_score = 'High';

CREATE INDEX IF NOT EXISTS idx_pl_low_etr
  ON fact_entity_pl (entity_id, fiscal_year, effective_rate_pct, ebt_usd)
  WHERE effective_rate_pct < 15;

-- Verify index usage:
EXPLAIN ANALYZE
SELECT * FROM fact_intercompany_txns
WHERE is_flagged = 'Y' AND fiscal_year = 2023;


-- ============================================================
-- SECTION 14: BUSINESS AND INTELLIGENCE
-- ============================================================

-- 14.1 Running total of tax paid across the group by month
SELECT
  EXTRACT(YEAR  FROM txn_date)::INT  AS yr,
  EXTRACT(MONTH FROM txn_date)::INT  AS mo,
  SUM(amount_usd)                    AS monthly_flow,
  SUM(SUM(amount_usd)) OVER (
    ORDER BY
      EXTRACT(YEAR  FROM txn_date),
      EXTRACT(MONTH FROM txn_date)
    ROWS BETWEEN UNBOUNDED PRECEDING AND CURRENT ROW
  )                                  AS running_total_usd
FROM fact_intercompany_txns
GROUP BY yr, mo
ORDER BY yr, mo;


-- 14.2 Pareto analysis — top 20% entities driving 80% of tax
WITH ranked AS (
  SELECT entity_id, country_name, region,
         SUM(tax_provision_usd) AS total_tax,
         SUM(SUM(tax_provision_usd)) OVER () AS grand_total,
         ROW_NUMBER() OVER (ORDER BY SUM(tax_provision_usd) DESC) AS rn,
         COUNT(*) OVER () AS total_entities
  FROM fact_entity_pl
  WHERE fiscal_year = 2023
  GROUP BY entity_id, country_name, region
)
SELECT entity_id, country_name, region,
  ROUND(total_tax/1e6, 2)                        AS tax_usd_m,
  ROUND(total_tax / grand_total * 100, 2)        AS pct_of_total,
  ROUND(SUM(total_tax) OVER (
    ORDER BY total_tax DESC
    ROWS BETWEEN UNBOUNDED PRECEDING AND CURRENT ROW
  ) / grand_total * 100, 2)                      AS cumulative_pct,
  CASE WHEN rn <= total_entities * 0.2
       THEN 'Top 20%' ELSE 'Bottom 80%'
  END                                            AS pareto_tier
FROM ranked
ORDER BY total_tax DESC;


-- 14.3 Month-over-month % change in intercompany flows
WITH monthly AS (
  SELECT
    DATE_TRUNC('month', txn_date)  AS month,
    SUM(amount_usd)                AS total_usd
  FROM fact_intercompany_txns
  GROUP BY DATE_TRUNC('month', txn_date)
)
SELECT
  TO_CHAR(month, 'YYYY-MM')        AS period,
  ROUND(total_usd/1e6, 2)          AS flow_usd_m,
  LAG(total_usd) OVER (ORDER BY month) AS prev_month,
  ROUND(
    (total_usd - LAG(total_usd) OVER (ORDER BY month))
    / NULLIF(LAG(total_usd) OVER (ORDER BY month), 0) * 100
  , 1)                             AS mom_change_pct
FROM monthly
ORDER BY month;


-- 14.4 Cohort analysis — entity vintage by year of incorporation region
WITH entity_first_txn AS (
  SELECT source_entity_id AS entity_id,
         MIN(fiscal_year)  AS first_active_year
  FROM fact_intercompany_txns
  GROUP BY source_entity_id
),
cohort AS (
  SELECT e.entity_id, e.region,
         f.first_active_year AS cohort_year
  FROM dim_entities e
  JOIN entity_first_txn f ON e.entity_id = f.entity_id
)
SELECT c.cohort_year, c.region,
  COUNT(DISTINCT c.entity_id)                   AS entities_in_cohort,
  ROUND(SUM(p.tax_provision_usd)/1e6, 2)        AS total_tax_usd_m,
  ROUND(AVG(p.effective_rate_pct), 2)           AS avg_etr
FROM cohort c
JOIN fact_entity_pl p ON c.entity_id = p.entity_id
GROUP BY c.cohort_year, c.region
ORDER BY c.cohort_year, c.region;


-- ============================================================
-- SECTION 15: DATA QUALITY
-- ============================================================

-- 15.1 Orphan records — fact rows with no matching dimension
SELECT 'fact_entity_pl'          AS fact_table,
       entity_id, fiscal_year, NULL AS txn_id
FROM fact_entity_pl
WHERE entity_id NOT IN (SELECT entity_id FROM dim_entities)

UNION ALL

SELECT 'fact_tax_filings',
       entity_id, fiscal_year, filing_id
FROM fact_tax_filings
WHERE entity_id NOT IN (SELECT entity_id FROM dim_entities)

UNION ALL

SELECT 'fact_intercompany_txns (source)',
       source_entity_id, fiscal_year, txn_id
FROM fact_intercompany_txns
WHERE source_entity_id NOT IN (SELECT entity_id FROM dim_entities)

UNION ALL

SELECT 'fact_intercompany_txns (target)',
       target_entity_id, fiscal_year, txn_id
FROM fact_intercompany_txns
WHERE target_entity_id NOT IN (SELECT entity_id FROM dim_entities);


-- 15.2 Duplicate transaction detection using ROW_NUMBER
WITH dupes AS (
  SELECT txn_id,
         source_entity_id, target_entity_id,
         txn_type, txn_date,
         amount_usd,
         ROW_NUMBER() OVER (
           PARTITION BY source_entity_id, target_entity_id,
                        txn_type, txn_date,
                        ROUND(amount_usd, 0)
           ORDER BY txn_id
         ) AS rn
  FROM fact_intercompany_txns
)
SELECT *
FROM dupes
WHERE rn > 1
ORDER BY source_entity_id, txn_date;


-- 15.3 Variance sign consistency check — flags data entry errors
SELECT txn_id, txn_date, amount_usd,
  arms_length_price_usd,
  transfer_price_variance_usd                      AS stored_variance,
  ROUND(amount_usd - arms_length_price_usd, 2)    AS computed_variance,
  ROUND(
    ABS(transfer_price_variance_usd
      - (amount_usd - arms_length_price_usd)), 2
  )                                                AS discrepancy
FROM fact_intercompany_txns
WHERE ABS(
  transfer_price_variance_usd
  - (amount_usd - arms_length_price_usd)
) > 0.01
ORDER BY discrepancy DESC;


-- 15.4 Completeness check — missing P&L or filing for every entity-year
WITH expected AS (
  SELECT e.entity_id, e.entity_name, e.country_name,
         g.yr AS fiscal_year
  FROM dim_entities e
  CROSS JOIN (
    SELECT generate_series(2020, 2023) AS yr
  ) g
)
SELECT x.entity_id, x.entity_name, x.country_name,
  x.fiscal_year,
  CASE WHEN p.entity_id IS NULL THEN 'MISSING' ELSE 'OK' END AS pl_status,
  CASE WHEN f.entity_id IS NULL THEN 'MISSING' ELSE 'OK' END AS filing_status
FROM expected x
LEFT JOIN fact_entity_pl p
  ON x.entity_id = p.entity_id AND x.fiscal_year = p.fiscal_year
LEFT JOIN fact_tax_filings f
  ON x.entity_id = f.entity_id AND x.fiscal_year = f.fiscal_year
WHERE p.entity_id IS NULL OR f.entity_id IS NULL
ORDER BY x.entity_id, x.fiscal_year;















-- ============================================================
-- END OF QUERY CHEATSHEET
-- ============================================================









