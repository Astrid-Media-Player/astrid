import { capitalizeTerm, useLibraryTerms } from "../../libraryTerms";
import { FilterChip } from "../../components/common/FilterChip";
import { Tooltip } from "../../components/common/Tooltip";
import type {
  CollectionDisplayFilterPayload,
  CollectionRuleFieldPayload,
  CollectionSchemaPayload,
  SmartQueryPayload,
  SmartRuleGroupPayload,
  SmartRulePayload,
} from "../../bridge/types";
import { Icon } from "../../components/common/Icon";
import { SegmentedControl } from "../../components/common/SegmentedControl";
import { Select } from "../../components/forms/Input";
import {
  SEARCHABLE_SELECT_THRESHOLD,
  SearchableSelect,
} from "../../components/forms/SearchableSelect";
import { t } from "../../i18n";

function ruleFieldLabel(candidate: { label: string }): string {
  return t(candidate.label);
}

function ruleOperatorLabel(op: string, labels: Record<string, string>): string {
  return t(labels[op] ?? op);
}

/**
 * The smart-collection rule builder: groups of `{field, op, value}` rules,
 * combined all / any, with the libraries they draw from and optional media
 * scope. The vocabulary comes from `collections.schema`, so the builder never
 * hardcodes the server's rule fields and operators.
 */
export function SmartRulesEditor({
  query,
  schema,
  libraries,
  onChange,
}: {
  query: SmartQueryPayload;
  schema?: CollectionSchemaPayload;
  libraries: { id: string; name: string }[];
  onChange: (next: SmartQueryPayload) => void;
}) {
  const terms = useLibraryTerms();
  const fields = schema?.fields ?? [];
  const operatorLabels = schema?.operatorLabels ?? {};
  const update = (patch: Partial<SmartQueryPayload>) => onChange({ ...query, ...patch });

  const updateGroup = (groupIndex: number, group: SmartRuleGroupPayload) => {
    const groups = query.groups.slice();
    groups[groupIndex] = group;
    update({ groups });
  };

  const updateRule = (groupIndex: number, ruleIndex: number, rule: SmartRulePayload) => {
    const group = query.groups[groupIndex];
    if (!group) return;
    const rules = group.rules.slice();
    rules[ruleIndex] = rule;
    updateGroup(groupIndex, { ...group, rules });
  };

  const addRule = (groupIndex?: number) => {
    const first = fields.find((field) => !field.isPersonalized) ?? fields[0];
    const fieldId = first?.id ?? "genre";
    const op = first?.ops[0] ?? "is";
    const rule: SmartRulePayload = {
      field: fieldId,
      op,
      value: "",
      valueMax: undefined,
      isBoolean: undefined,
    };
    const groups = query.groups.slice();
    if (groupIndex === undefined || !groups[groupIndex]) {
      groups.push({ match: "all", rules: [rule] });
    } else {
      const group = groups[groupIndex]!;
      groups[groupIndex] = { ...group, rules: [...group.rules, rule] };
    }
    update({ groups });
  };

  const removeRule = (groupIndex: number, ruleIndex: number) => {
    const groups = query.groups
      .map((group, index) =>
        index === groupIndex
          ? { ...group, rules: group.rules.filter((_, i) => i !== ruleIndex) }
          : group,
      )
      .filter((group) => group.rules.length > 0);
    update({ groups });
  };

  const removeGroup = (groupIndex: number) => {
    update({ groups: query.groups.filter((_, index) => index !== groupIndex) });
  };

  const toggleLibrary = (id: string) => {
    const set = new Set(query.libraryIDs);
    if (set.has(id)) set.delete(id);
    else set.add(id);
    update({ libraryIDs: [...set] });
  };

  const hasCompleteRule = query.groups.some((group) =>
    group.rules.some((rule) => ruleIsComplete(rule)),
  );

  return (
    <div className="astrid-rules">
      {/* The query's shared options sit in the same two-column field grid as
          the rest of the sheet's forms. */}
      <div className="astrid-collection-form__grid">
        <Select
          label={t("Combine groups")}
          value={query.match === "any" ? "any" : "all"}
          onChange={(event) => update({ match: event.target.value })}
        >
          <option value="all">{t("All rules")}</option>
          <option value="any">{t("Any rule")}</option>
        </Select>
        <Select
          label={t("Media type")}
          value={query.mediaScope}
          onChange={(event) => update({ mediaScope: event.target.value })}
        >
          <option value="">{t("Any")}</option>
          <option value="movie">{capitalizeTerm(terms.movies.plural)}</option>
          <option value="series">{capitalizeTerm(terms.shows.plural)}</option>
          <option value="episode">{t("Episodes")}</option>
        </Select>
      </div>

      {libraries.length > 0 ? (
        <div className="astrid-field">
          <span className="astrid-field__label">{t("Libraries")}</span>
          <div className="astrid-rules__chips">
            <FilterChip
              selected={query.libraryIDs.length === 0}
              onClick={() => update({ libraryIDs: [] })}
            >
              {t("All libraries")}
            </FilterChip>
            {libraries.map((library) => (
              <FilterChip
                key={library.id}
                selected={query.libraryIDs.includes(library.id)}
                onClick={() => toggleLibrary(library.id)}
              >
                {library.name}
              </FilterChip>
            ))}
          </div>
        </div>
      ) : null}

      {query.groups.length === 0 ? (
        <button type="button" className="astrid-rules__add" onClick={() => addRule()}>
          {t("Add rule")}
        </button>
      ) : (
        <div className="astrid-rules__groups">
          {query.groups.map((group, groupIndex) => (
            <div key={groupIndex} className="astrid-rules__group">
              {query.groups.length > 1 ? (
                <div className="astrid-rules__group-header">
                  <Select
                    label={t("Combine rules")}
                    value={group.match === "any" ? "any" : "all"}
                    onChange={(event) =>
                      updateGroup(groupIndex, { ...group, match: event.target.value })
                    }
                  >
                    <option value="all">{t("All rules")}</option>
                    <option value="any">{t("Any rule")}</option>
                  </Select>
                  <Tooltip label={t("Remove group")}>
                    <button
                      type="button"
                      className="astrid-rules__icon-button"
                      aria-label={t("Remove group")}
                      onClick={() => removeGroup(groupIndex)}
                    >
                      <Icon name="trash" size={14} />
                    </button>
                  </Tooltip>
                </div>
              ) : null}
              <div className="astrid-rules__rows">
                {group.rules.map((rule, ruleIndex) => (
                  <RuleRow
                    key={ruleIndex}
                    number={ruleIndex + 1}
                    rule={rule}
                    fields={fields}
                    operatorLabels={operatorLabels}
                    onChange={(next) => updateRule(groupIndex, ruleIndex, next)}
                    onRemove={() => removeRule(groupIndex, ruleIndex)}
                  />
                ))}
              </div>
              <button
                type="button"
                className="astrid-rules__add"
                onClick={() => addRule(groupIndex)}
              >
                {t("Add rule")}
              </button>
            </div>
          ))}
          <button type="button" className="astrid-rules__add" onClick={() => addRule()}>
            {t("Add rule group")}
          </button>
        </div>
      )}

      {!hasCompleteRule ? (
        <p className="astrid-rules__writing">
          {t("Add at least one complete rule before saving.")}
        </p>
      ) : null}
    </div>
  );
}

/** Whether a rule has a field, an operator and a non-blank value (or range). */
export function ruleIsComplete(rule: SmartRulePayload): boolean {
  if (!rule.field.trim() || !rule.op.trim()) return false;
  const isBoolean = rule.isBoolean !== undefined;
  if (isBoolean) return true;
  if (rule.op === "between") return rule.value.trim() !== "" && (rule.valueMax ?? "").trim() !== "";
  return rule.value.trim() !== "";
}

/** Whether the query has at least one complete rule (what Create/Save needs). */
export function queryHasCompleteRule(query: SmartQueryPayload): boolean {
  return query.groups.some((group) => group.rules.some((rule) => ruleIsComplete(rule)));
}

function RuleRow({
  number,
  rule,
  fields,
  operatorLabels,
  onChange,
  onRemove,
}: {
  number: number;
  rule: SmartRulePayload;
  fields: CollectionRuleFieldPayload[];
  operatorLabels: Record<string, string>;
  onChange: (next: SmartRulePayload) => void;
  onRemove: () => void;
}) {
  const known = fields.find((field) => field.id === rule.field);
  const locked = !known && fields.length > 0;
  const field = known ?? fields[0];
  const ops = field?.ops ?? ["is"];
  const kind = field?.valueKind ?? "text";
  const isBoolean = kind === "boolean" || rule.isBoolean !== undefined;
  const isBetween = rule.op === "between";
  const fieldOptions = fields.map((candidate) => ({
    value: candidate.id,
    label: ruleFieldLabel(candidate),
  }));
  const operatorOptions = ops.map((op) => ({
    value: op,
    label: ruleOperatorLabel(op, operatorLabels),
  }));

  const changeField = (id: string) => {
    const nextField = fields.find((candidate) => candidate.id === id);
    const nextOps = nextField?.ops ?? ops;
    const nextOp = nextOps.includes(rule.op) ? rule.op : (nextOps[0] ?? "is");
    onChange({
      field: id,
      op: nextOp,
      value: nextField?.valueKind === "boolean" ? "" : rule.value,
      valueMax: undefined,
      isBoolean: nextField?.valueKind === "boolean" ? (rule.isBoolean ?? true) : undefined,
    });
  };

  return (
    <div
      className="astrid-rules__row"
      data-between={isBetween || undefined}
      role="group"
      aria-label={t("Rule {number}", { number })}
    >
      {locked || rule.field === "" ? (
        <span className="astrid-rules__locked">{rule.field}</span>
      ) : fieldOptions.length > SEARCHABLE_SELECT_THRESHOLD ? (
        <SearchableSelect
          className="astrid-rules__cell astrid-rules__field"
          aria-label={t("Field")}
          value={rule.field}
          options={fieldOptions}
          searchLabel={t("Search fields")}
          onChange={changeField}
        />
      ) : (
        <Select
          className="astrid-rules__cell astrid-rules__field"
          aria-label={t("Field")}
          value={rule.field}
          onChange={(event) => changeField(event.target.value)}
        >
          {fields.map((candidate) => (
            <option key={candidate.id} value={candidate.id}>
              {ruleFieldLabel(candidate)}
            </option>
          ))}
        </Select>
      )}
      {operatorOptions.length > SEARCHABLE_SELECT_THRESHOLD ? (
        <SearchableSelect
          className="astrid-rules__cell astrid-rules__op"
          aria-label={t("Operator")}
          value={rule.op}
          options={operatorOptions}
          searchLabel={t("Search operators")}
          onChange={(op) =>
            onChange({
              ...rule,
              op,
              valueMax: op === "between" ? rule.valueMax : undefined,
            })
          }
        />
      ) : (
        <Select
          className="astrid-rules__cell astrid-rules__op"
          aria-label={t("Operator")}
          value={rule.op}
          onChange={(event) =>
            onChange({
              ...rule,
              op: event.target.value,
              valueMax: event.target.value === "between" ? rule.valueMax : undefined,
            })
          }
        >
          {ops.map((op) => (
            <option key={op} value={op}>
              {ruleOperatorLabel(op, operatorLabels)}
            </option>
          ))}
        </Select>
      )}
      {isBoolean ? (
        <Select
          className="astrid-rules__cell astrid-rules__value"
          aria-label={t("Value")}
          value={rule.isBoolean === false ? "false" : "true"}
          onChange={(event) =>
            onChange({ ...rule, value: "", isBoolean: event.target.value === "true" })
          }
        >
          <option value="true">{t("Yes")}</option>
          <option value="false">{t("No")}</option>
        </Select>
      ) : isBetween ? (
        <span className="astrid-rules__range astrid-rules__cell">
          <input
            className="astrid-input astrid-rules__value"
            aria-label={t("Value")}
            inputMode={kind === "number" || kind === "year" ? "decimal" : undefined}
            placeholder={kind === "year" ? "1990" : kind === "date" ? "2024-01-31" : undefined}
            value={rule.value}
            spellCheck={false}
            onChange={(event) => onChange({ ...rule, value: event.target.value })}
          />
          <span className="astrid-rules__to" aria-hidden="true">
            {t("to")}
          </span>
          <input
            className="astrid-input astrid-rules__value"
            aria-label={t("to")}
            inputMode={kind === "number" || kind === "year" ? "decimal" : undefined}
            value={rule.valueMax ?? ""}
            spellCheck={false}
            onChange={(event) => onChange({ ...rule, valueMax: event.target.value })}
          />
        </span>
      ) : (
        <input
          className="astrid-rules__cell astrid-rules__value astrid-input"
          aria-label={t("Value")}
          inputMode={kind === "number" || kind === "year" ? "decimal" : undefined}
          placeholder={
            kind === "year"
              ? "1990"
              : kind === "date"
                ? "2024-01-31"
                : kind === "date" && (rule.op === "in_last" || rule.op === "not_in_last")
                  ? "30d"
                  : undefined
          }
          value={rule.value}
          spellCheck={false}
          onChange={(event) => onChange({ ...rule, value: event.target.value })}
        />
      )}
      <Tooltip label={t("Remove rule")}>
        <button
          type="button"
          className="astrid-rules__icon-button"
          aria-label={t("Remove rule")}
          onClick={onRemove}
        >
          <Icon name="close" size={14} />
        </button>
      </Tooltip>
    </div>
  );
}

/** The "Show only" display filter presets (watched / media). */
export function DisplayFilterEditor({
  filter,
  presets,
  onChange,
}: {
  filter: CollectionDisplayFilterPayload;
  presets: { watched: string[]; media: string[] };
  onChange: (next: CollectionDisplayFilterPayload) => void;
}) {
  const terms = useLibraryTerms();
  const watchedLabels: Record<string, string> = {
    all: t("All"),
    watched: t("Watched"),
    unwatched: t("Unwatched"),
  };
  const mediaLabels: Record<string, string> = {
    all: t("All"),
    movie: capitalizeTerm(terms.movies.plural),
    series: capitalizeTerm(terms.shows.plural),
  };
  const watchedOptions = (
    presets.watched.length > 0 ? presets.watched : ["all", "watched", "unwatched"]
  ).map((value) => ({
    value,
    label: watchedLabels[value] ?? value,
  }));
  const mediaOptions = (presets.media.length > 0 ? presets.media : ["all", "movie", "series"]).map(
    (value) => ({
      value,
      label: mediaLabels[value] ?? value,
    }),
  );
  return (
    <div className="astrid-display-filter">
      <div className="astrid-display-filter__row">
        <span className="astrid-display-filter__label">{t("Watched")}</span>
        <SegmentedControl
          value={filter.watched || "all"}
          options={watchedOptions}
          onChange={(next) => onChange({ ...filter, watched: next })}
          ariaLabel={t("Watched")}
        />
      </div>
      <div className="astrid-display-filter__row">
        <span className="astrid-display-filter__label">{t("Media")}</span>
        <SegmentedControl
          value={filter.media || "all"}
          options={mediaOptions}
          onChange={(next) => onChange({ ...filter, media: next })}
          ariaLabel={t("Media")}
        />
      </div>
    </div>
  );
}
