// FLC member GraphQL queries — Neo4j-GraphQL flavor.
//
// Schema notes (discovered via introspection 2026-05-10):
//   - Read queries require Authorization: Bearer <JWT> (unauthenticated → "Unauthenticated").
//   - Member.id is a uuid-formatted ID.
//   - Filtering follows Neo4j-GraphQL conventions: <field>_EQ, <field>_IN,
//     <relation>_SOME (matches if any related node satisfies), _ALL, _NONE.
//   - The 7 leadership levels each expose a leads<Level>_SOME and
//     isAdminFor<Level>_SOME filter (Bacenta has no isAdminFor — only leads).
//
// The app's universe is leaders + admins only. Every query below adds an
// OR-of-leadership-relationship filter to exclude regular members.

import { gql } from 'graphql-request'

// ─── Fragments ──────────────────────────────────────────────────────────────
// Fields shared across every Member fetch. Keep this minimal — we only sync
// what we need into member_profiles. Pull more later if a screen needs it.
export const MEMBER_FIELDS = gql`
  fragment MemberFields on Member {
    id
    title { name }
    firstName
    middleName
    lastName
    fullName
    email
    phoneNumber
    whatsappNumber
    pictureUrl
    bacenta { id name }
    leadsBacenta { id name governorship { id name council { id name stream { id name campus { id name oversight { id name denomination { id name } } } } } } }
    leadsGovernorship { id name council { id name stream { id name campus { id name oversight { id name denomination { id name } } } } } }
    leadsCouncil { id name stream { id name campus { id name oversight { id name denomination { id name } } } } }
    leadsStream { id name campus { id name oversight { id name denomination { id name } } } }
    leadsCampus { id name oversight { id name denomination { id name } } }
    leadsOversight { id name denomination { id name } }
    leadsDenomination { id name }
    isAdminForGovernorship { id name council { id name stream { id name campus { id name oversight { id name denomination { id name } } } } } }
    isAdminForCouncil { id name stream { id name campus { id name oversight { id name denomination { id name } } } } }
    isAdminForStream { id name campus { id name oversight { id name denomination { id name } } } }
    isAdminForCampus { id name oversight { id name denomination { id name } } }
    isAdminForOversight { id name denomination { id name } }
    isAdminForDenomination { id name }
    isArrivalsAdminForGovernorship { id name }
    isArrivalsAdminForCouncil { id name }
    isArrivalsAdminForStream { id name }
    isArrivalsAdminForCampus { id name }
    isArrivalsCounterForStream { id name }
    isArrivalsPayerForCouncil { id name }
    isTellerForStream { id name }
  }
`

// ─── Filter snippet — "is a leader OR admin somewhere" ──────────────────────
// Used as the OR clause of every member-listing query. Keeps regular non-
// leadership members out of the app's universe. Centralised here so the
// definition of "leader" is in one place.
const LEADER_OR_ADMIN_OR_FILTER = `OR: [
    { leadsBacenta_SOME: {} },
    { leadsGovernorship_SOME: {} },
    { leadsCouncil_SOME: {} },
    { leadsStream_SOME: {} },
    { leadsCampus_SOME: {} },
    { leadsOversight_SOME: {} },
    { leadsDenomination_SOME: {} },
    { isAdminForGovernorship_SOME: {} },
    { isAdminForCouncil_SOME: {} },
    { isAdminForStream_SOME: {} },
    { isAdminForCampus_SOME: {} },
    { isAdminForOversight_SOME: {} },
    { isAdminForDenomination_SOME: {} }
  ]`

// ─── GET_MEMBER_BY_ID ───────────────────────────────────────────────────────
// Fetch a single member by graph id.
// Note: we removed the LEADER_OR_ADMIN_OR_FILTER from this query because the
// Neo4j _SOME:{} filter has odd semantics (matches any member regardless of
// whether the relationship list is populated), making it a no-op here. The
// `isLeaderOrAdmin()` helper performs the real check on the returned node.
export const GET_MEMBER_BY_ID = gql`
  ${MEMBER_FIELDS}
  query GetMemberById($id: ID!) {
    members(where: { id: { eq: $id } }) {
      ...MemberFields
    }
  }
`

export const GET_MEMBER_BY_EMAIL = gql`
  ${MEMBER_FIELDS}
  query GetMemberByEmail($email: String!) {
    members(where: { email: { eq: $email } }) {
      ...MemberFields
    }
  }
`

export const GET_MEMBER_BY_ID_OR_EMAIL = gql`
  ${MEMBER_FIELDS}
  query GetMemberByIdOrEmail($id: ID!, $email: String!) {
    members(
      where: {
        OR: [
          { id: { eq: $id } },
          { email: { eq: $email } }
        ]
      }
    ) {
      ...MemberFields
    }
  }
`

// ─── GET_MEMBERS_IN_SCOPE ───────────────────────────────────────────────────
// Returns every leader/admin whose leads* or isAdminFor* relationship targets
// a node within the given scope.
//
// Scope hierarchy (lowest → highest):
//   bacenta → governorship → council → stream → campus → oversight → denomination
//
// "In scope" means: the leader's relationship target either IS the scope
// node, OR sits at a child level under it. The Neo4j-GraphQL `_SOME` filter
// accepts a nested where, so we can express "leads a Bacenta whose
// governorship.id_EQ X" by filtering Bacenta.governorship_SOME.id_EQ X.
//
// We build this query dynamically in membersApi.js to keep the generated
// where clause shallow per scope. Each scope-targeting query is its own
// constant below.

export const GET_MEMBERS_FOR_BACENTA = gql`
  ${MEMBER_FIELDS}
  query GetMembersForBacenta($churchId: ID!) {
    members(
      where: {
        OR: [
          { leadsBacenta: { some: { id: { eq: $churchId } } } }
        ]
      }
    ) {
      ...MemberFields
    }
  }
`

export const GET_MEMBERS_FOR_GOVERNORSHIP = gql`
  ${MEMBER_FIELDS}
  query GetMembersForGovernorship($churchId: ID!) {
    members(
      where: {
        OR: [
          { leadsGovernorship: { some: { id: { eq: $churchId } } } },
          { isAdminForGovernorship: { some: { id: { eq: $churchId } } } },
          { leadsBacenta: { some: { governorship: { id: { eq: $churchId } } } } }
        ]
      }
    ) {
      ...MemberFields
    }
  }
`

export const GET_MEMBERS_FOR_COUNCIL = gql`
  ${MEMBER_FIELDS}
  query GetMembersForCouncil($churchId: ID!) {
    members(
      where: {
        OR: [
          { leadsCouncil: { some: { id: { eq: $churchId } } } },
          { isAdminForCouncil: { some: { id: { eq: $churchId } } } },
          { leadsGovernorship: { some: { council: { id: { eq: $churchId } } } } },
          { isAdminForGovernorship: { some: { council: { id: { eq: $churchId } } } } },
          { leadsBacenta: { some: { governorship: { council: { id: { eq: $churchId } } } } } }
        ]
      }
    ) {
      ...MemberFields
    }
  }
`

export const GET_MEMBERS_FOR_STREAM = gql`
  ${MEMBER_FIELDS}
  query GetMembersForStream($churchId: ID!) {
    members(
      where: {
        OR: [
          { leadsStream: { some: { id: { eq: $churchId } } } },
          { isAdminForStream: { some: { id: { eq: $churchId } } } },
          { leadsCouncil: { some: { stream: { id: { eq: $churchId } } } } },
          { isAdminForCouncil: { some: { stream: { id: { eq: $churchId } } } } },
          { leadsGovernorship: { some: { council: { stream: { id: { eq: $churchId } } } } } },
          { isAdminForGovernorship: { some: { council: { stream: { id: { eq: $churchId } } } } } },
          { leadsBacenta: { some: { governorship: { council: { stream: { id: { eq: $churchId } } } } } } }
        ]
      }
    ) {
      ...MemberFields
    }
  }
`

export const GET_MEMBERS_FOR_CAMPUS = gql`
  ${MEMBER_FIELDS}
  query GetMembersForCampus($churchId: ID!) {
    members(
      where: {
        OR: [
          { leadsCampus: { some: { id: { eq: $churchId } } } },
          { isAdminForCampus: { some: { id: { eq: $churchId } } } },
          { leadsStream: { some: { campus: { id: { eq: $churchId } } } } },
          { isAdminForStream: { some: { campus: { id: { eq: $churchId } } } } },
          { leadsCouncil: { some: { stream: { campus: { id: { eq: $churchId } } } } } },
          { isAdminForCouncil: { some: { stream: { campus: { id: { eq: $churchId } } } } } },
          { leadsGovernorship: { some: { council: { stream: { campus: { id: { eq: $churchId } } } } } } },
          { isAdminForGovernorship: { some: { council: { stream: { campus: { id: { eq: $churchId } } } } } } },
          { leadsBacenta: { some: { governorship: { council: { stream: { campus: { id: { eq: $churchId } } } } } } } }
        ]
      }
    ) {
      ...MemberFields
    }
  }
`

export const GET_MEMBERS_FOR_OVERSIGHT = gql`
  ${MEMBER_FIELDS}
  query GetMembersForOversight($churchId: ID!) {
    members(
      where: {
        OR: [
          { leadsOversight: { some: { id: { eq: $churchId } } } },
          { isAdminForOversight: { some: { id: { eq: $churchId } } } },
          { leadsCampus: { some: { oversight: { id: { eq: $churchId } } } } },
          { isAdminForCampus: { some: { oversight: { id: { eq: $churchId } } } } },
          { leadsStream: { some: { campus: { oversight: { id: { eq: $churchId } } } } } },
          { isAdminForStream: { some: { campus: { oversight: { id: { eq: $churchId } } } } } },
          { leadsCouncil: { some: { stream: { campus: { oversight: { id: { eq: $churchId } } } } } } },
          { isAdminForCouncil: { some: { stream: { campus: { oversight: { id: { eq: $churchId } } } } } } },
          { leadsGovernorship: { some: { council: { stream: { campus: { oversight: { id: { eq: $churchId } } } } } } } },
          { isAdminForGovernorship: { some: { council: { stream: { campus: { oversight: { id: { eq: $churchId } } } } } } } },
          { leadsBacenta: { some: { governorship: { council: { stream: { campus: { oversight: { id: { eq: $churchId } } } } } } } } }
        ]
      }
    ) {
      ...MemberFields
    }
  }
`

export const GET_MEMBERS_FOR_DENOMINATION = gql`
  ${MEMBER_FIELDS}
  query GetMembersForDenomination($churchId: ID!) {
    members(
      where: {
        OR: [
          { leadsDenomination: { some: { id: { eq: $churchId } } } },
          { isAdminForDenomination: { some: { id: { eq: $churchId } } } },
          { leadsOversight: { some: { denomination: { id: { eq: $churchId } } } } },
          { isAdminForOversight: { some: { denomination: { id: { eq: $churchId } } } } },
          { leadsCampus: { some: { oversight: { denomination: { id: { eq: $churchId } } } } } },
          { isAdminForCampus: { some: { oversight: { denomination: { id: { eq: $churchId } } } } } },
          { leadsStream: { some: { campus: { oversight: { denomination: { id: { eq: $churchId } } } } } } },
          { isAdminForStream: { some: { campus: { oversight: { denomination: { id: { eq: $churchId } } } } } } },
          { leadsCouncil: { some: { stream: { campus: { oversight: { denomination: { id: { eq: $churchId } } } } } } } },
          { isAdminForCouncil: { some: { stream: { campus: { oversight: { denomination: { id: { eq: $churchId } } } } } } } },
          { leadsGovernorship: { some: { council: { stream: { campus: { oversight: { denomination: { id: { eq: $churchId } } } } } } } } },
          { isAdminForGovernorship: { some: { council: { stream: { campus: { oversight: { denomination: { id: { eq: $churchId } } } } } } } } },
          { leadsBacenta: { some: { governorship: { council: { stream: { campus: { oversight: { denomination: { id: { eq: $churchId } } } } } } } } } }
        ]
      }
    ) {
      ...MemberFields
    }
  }
`

// ─── Pick the right query for a scope level ─────────────────────────────────
export const SCOPE_QUERIES = {
  bacenta:      GET_MEMBERS_FOR_BACENTA,
  governorship: GET_MEMBERS_FOR_GOVERNORSHIP,
  council:      GET_MEMBERS_FOR_COUNCIL,
  stream:       GET_MEMBERS_FOR_STREAM,
  campus:       GET_MEMBERS_FOR_CAMPUS,
  oversight:    GET_MEMBERS_FOR_OVERSIGHT,
  denomination: GET_MEMBERS_FOR_DENOMINATION,
}

// ─── GET_ALL_MEMBERS_PAGE ───────────────────────────────────────────────────
// Unscoped, paginated dump of every Member in the graph. Used by the super-
// admin "Sync Members" tool to pre-populate Supabase before users log in.
// The client filters down to leaders/admins via isLeaderOrAdmin().
export const GET_ALL_MEMBERS_PAGE = gql`
  ${MEMBER_FIELDS}
  query GetAllMembersPage($limit: Int!, $offset: Int!) {
    members(limit: $limit, offset: $offset) {
      ...MemberFields
    }
  }
`

// ─── Hierarchy walks ────────────────────────────────────────────────────────
// One query per starting level; each walks up to denomination so we can
// build the full ancestor chain for any church node.

export const GET_BACENTA_ANCESTORS = gql`
  query GetBacentaAncestors($id: ID!) {
    bacentas(where: { id_EQ: $id }, limit: 1) {
      id name
      governorship { id name
        council { id name
          stream { id name
            campus { id name
              oversight { id name
                denomination { id name }
              }
            }
          }
        }
      }
    }
  }
`

export const GET_GOVERNORSHIP_ANCESTORS = gql`
  query GetGovernorshipAncestors($id: ID!) {
    governorships(where: { id_EQ: $id }, limit: 1) {
      id name
      council { id name
        stream { id name
          campus { id name
            oversight { id name
              denomination { id name }
            }
          }
        }
      }
    }
  }
`

export const GET_COUNCIL_ANCESTORS = gql`
  query GetCouncilAncestors($id: ID!) {
    councils(where: { id_EQ: $id }, limit: 1) {
      id name
      stream { id name
        campus { id name
          oversight { id name
            denomination { id name }
          }
        }
      }
    }
  }
`

export const GET_STREAM_ANCESTORS = gql`
  query GetStreamAncestors($id: ID!) {
    streams(where: { id_EQ: $id }, limit: 1) {
      id name
      campus { id name
        oversight { id name
          denomination { id name }
        }
      }
    }
  }
`

export const GET_CAMPUS_ANCESTORS = gql`
  query GetCampusAncestors($id: ID!) {
    campuses(where: { id_EQ: $id }, limit: 1) {
      id name
      oversight { id name
        denomination { id name }
      }
    }
  }
`

export const GET_OVERSIGHT_ANCESTORS = gql`
  query GetOversightAncestors($id: ID!) {
    oversights(where: { id_EQ: $id }, limit: 1) {
      id name
      denomination { id name }
    }
  }
`

export const ANCESTOR_QUERIES = {
  bacenta:      GET_BACENTA_ANCESTORS,
  governorship: GET_GOVERNORSHIP_ANCESTORS,
  council:      GET_COUNCIL_ANCESTORS,
  stream:       GET_STREAM_ANCESTORS,
  campus:       GET_CAMPUS_ANCESTORS,
  oversight:    GET_OVERSIGHT_ANCESTORS,
  // denomination has no ancestors
}

// ─── Child-scope counts ─────────────────────────────────────────────────────
// For each level, count the direct children. Used for the "Councils: N"
// style stat card on the dashboard.
//
// Each query returns { <pluralChild>Connection: { totalCount } } — Neo4j-
// GraphQL exposes counts via the *Connection siblings.

export const COUNT_GOVERNORSHIPS_IN_COUNCIL = gql`
  query CountGovernorshipsInCouncil($id: ID!) {
    governorshipsConnection(where: { council: { id_EQ: $id } }) { totalCount }
  }
`

export const COUNT_COUNCILS_IN_STREAM = gql`
  query CountCouncilsInStream($id: ID!) {
    councilsConnection(where: { stream: { id_EQ: $id } }) { totalCount }
  }
`

export const COUNT_STREAMS_IN_CAMPUS = gql`
  query CountStreamsInCampus($id: ID!) {
    streamsConnection(where: { campus: { id_EQ: $id } }) { totalCount }
  }
`

export const COUNT_CAMPUSES_IN_OVERSIGHT = gql`
  query CountCampusesInOversight($id: ID!) {
    campusesConnection(where: { oversight: { id_EQ: $id } }) { totalCount }
  }
`

export const COUNT_OVERSIGHTS_IN_DENOMINATION = gql`
  query CountOversightsInDenomination($id: ID!) {
    oversightsConnection(where: { denomination: { id_EQ: $id } }) { totalCount }
  }
`

export const COUNT_BACENTAS_IN_GOVERNORSHIP = gql`
  query CountBacentasInGovernorship($id: ID!) {
    bacentasConnection(where: { governorship: { id_EQ: $id } }) { totalCount }
  }
`

// Map parent-level → child count query.
export const CHILD_COUNT_QUERIES = {
  governorship: COUNT_BACENTAS_IN_GOVERNORSHIP,
  council:      COUNT_GOVERNORSHIPS_IN_COUNCIL,
  stream:       COUNT_COUNCILS_IN_STREAM,
  campus:       COUNT_STREAMS_IN_CAMPUS,
  oversight:    COUNT_CAMPUSES_IN_OVERSIGHT,
  denomination: COUNT_OVERSIGHTS_IN_DENOMINATION,
}

// ─── List child church nodes (id + name) for a given parent ─────────────────
// Used by ScopeBreakdown to anchor groups so empty child scopes still appear.

export const LIST_BACENTAS_IN_GOVERNORSHIP = gql`
  query ListBacentasInGovernorship($id: ID!) {
    bacentas(where: { governorship: { id_EQ: $id } }) { id name }
  }
`

export const LIST_GOVERNORSHIPS_IN_COUNCIL = gql`
  query ListGovernorshipsInCouncil($id: ID!) {
    governorships(where: { council: { id_EQ: $id } }) { id name }
  }
`

export const LIST_COUNCILS_IN_STREAM = gql`
  query ListCouncilsInStream($id: ID!) {
    councils(where: { stream: { id_EQ: $id } }) { id name }
  }
`

export const LIST_STREAMS_IN_CAMPUS = gql`
  query ListStreamsInCampus($id: ID!) {
    streams(where: { campus: { id_EQ: $id } }) { id name }
  }
`

export const LIST_CAMPUSES_IN_OVERSIGHT = gql`
  query ListCampusesInOversight($id: ID!) {
    campuses(where: { oversight: { id_EQ: $id } }) { id name }
  }
`

export const LIST_OVERSIGHTS_IN_DENOMINATION = gql`
  query ListOversightsInDenomination($id: ID!) {
    oversights(where: { denomination: { id_EQ: $id } }) { id name }
  }
`

export const CHILD_LIST_QUERIES = {
  governorship: LIST_BACENTAS_IN_GOVERNORSHIP,
  council:      LIST_GOVERNORSHIPS_IN_COUNCIL,
  stream:       LIST_COUNCILS_IN_STREAM,
  campus:       LIST_STREAMS_IN_CAMPUS,
  oversight:    LIST_CAMPUSES_IN_OVERSIGHT,
  denomination: LIST_OVERSIGHTS_IN_DENOMINATION,
}

// ─── Child-scope leaders ─────────────────────────────────────────────────────
// For a parent scope, fetch every member who LEADS one of its direct child
// churches, along with which child church(es) they lead. This is the
// authoritative leader ↔ church mapping — profile rows only carry generic
// role strings (e.g. "leaderBacenta") and cannot say WHICH bacenta someone
// leads, so deriving the leader from profiles shows the wrong person.
// One query per drill view; uses the same nested-_SOME filters as the
// GET_MEMBERS_FOR_* queries above.

export const LEADERS_OF_BACENTAS_IN_GOVERNORSHIP = gql`
  query LeadersOfBacentasInGovernorship($id: ID!) {
    members(where: { leadsBacenta_SOME: { governorship: { id_EQ: $id } } }) {
      id firstName lastName pictureUrl
      leadsBacenta { id }
    }
  }
`

export const LEADERS_OF_GOVERNORSHIPS_IN_COUNCIL = gql`
  query LeadersOfGovernorshipsInCouncil($id: ID!) {
    members(where: { leadsGovernorship_SOME: { council: { id_EQ: $id } } }) {
      id firstName lastName pictureUrl
      leadsGovernorship { id }
    }
  }
`

export const LEADERS_OF_COUNCILS_IN_STREAM = gql`
  query LeadersOfCouncilsInStream($id: ID!) {
    members(where: { leadsCouncil_SOME: { stream: { id_EQ: $id } } }) {
      id firstName lastName pictureUrl
      leadsCouncil { id }
    }
  }
`

export const LEADERS_OF_STREAMS_IN_CAMPUS = gql`
  query LeadersOfStreamsInCampus($id: ID!) {
    members(where: { leadsStream_SOME: { campus: { id_EQ: $id } } }) {
      id firstName lastName pictureUrl
      leadsStream { id }
    }
  }
`

export const LEADERS_OF_CAMPUSES_IN_OVERSIGHT = gql`
  query LeadersOfCampusesInOversight($id: ID!) {
    members(where: { leadsCampus_SOME: { oversight: { id_EQ: $id } } }) {
      id firstName lastName pictureUrl
      leadsCampus { id }
    }
  }
`

export const LEADERS_OF_OVERSIGHTS_IN_DENOMINATION = gql`
  query LeadersOfOversightsInDenomination($id: ID!) {
    members(where: { leadsOversight_SOME: { denomination: { id_EQ: $id } } }) {
      id firstName lastName pictureUrl
      leadsOversight { id }
    }
  }
`

// Map parent-level → { query, field naming the led-churches array }.
export const CHILD_LEADER_QUERIES = {
  governorship: { query: LEADERS_OF_BACENTAS_IN_GOVERNORSHIP,     ledField: 'leadsBacenta' },
  council:      { query: LEADERS_OF_GOVERNORSHIPS_IN_COUNCIL,     ledField: 'leadsGovernorship' },
  stream:       { query: LEADERS_OF_COUNCILS_IN_STREAM,           ledField: 'leadsCouncil' },
  campus:       { query: LEADERS_OF_STREAMS_IN_CAMPUS,            ledField: 'leadsStream' },
  oversight:    { query: LEADERS_OF_CAMPUSES_IN_OVERSIGHT,        ledField: 'leadsCampus' },
  denomination: { query: LEADERS_OF_OVERSIGHTS_IN_DENOMINATION,   ledField: 'leadsOversight' },
}


// ─── SEARCH_CHURCHES ─────────────────────────────────────────────────────
// Used by the superadmin's "create event for any church" picker. Runs one
// filtered list per level in a single GraphQL document; client filters out
// empty arrays and tags each result with its level.
// Uses OR of _CONTAINS (title-case) + _CONTAINS (lowercase) because the
// schema only exposes case-sensitive _CONTAINS (not _CONTAINS_INSENSITIVE).
// We don't include bacentas because superadmin event creation typically
// targets council level and above; opening that list would also balloon
// the response (~1700 rows on prod).
export const SEARCH_CHURCHES = gql`
  query SearchChurches($q: String!, $qLower: String!, $limit: Int!) {
    denominations(where: { OR: [{ name: { contains: $q } }, { name: { contains: $qLower } }] }, limit: $limit) { id name }
    oversights(where: { OR: [{ name: { contains: $q } }, { name: { contains: $qLower } }] }, limit: $limit) { id name }
    campuses(where: { OR: [{ name: { contains: $q } }, { name: { contains: $qLower } }] }, limit: $limit) { id name }
    streams(where: { OR: [{ name: { contains: $q } }, { name: { contains: $qLower } }] }, limit: $limit) { id name }
    councils(where: { OR: [{ name: { contains: $q } }, { name: { contains: $qLower } }] }, limit: $limit) { id name }
    governorships(where: { OR: [{ name: { contains: $q } }, { name: { contains: $qLower } }] }, limit: $limit) { id name }
  }
`

export const SEARCH_MEMBERS_BY_NAME = gql`
  ${MEMBER_FIELDS}
  query SearchMembersByName($q: String!, $qLower: String!, $limit: Int!) {
    members(
      where: {
        OR: [
          { firstName: { contains: $q } }
          { firstName: { contains: $qLower } }
          { lastName: { contains: $q } }
          { lastName: { contains: $qLower } }
          { firstName: { startsWith: $q } }
          { firstName: { startsWith: $qLower } }
          { lastName: { startsWith: $q } }
          { lastName: { startsWith: $qLower } }
        ]
      }
      limit: $limit
    ) {
      ...MemberFields
    }
  }
`

/** Lean projection for typeaheads — no hierarchy chains. Enough for
 *  isLeaderOrAdmin filtering + displaying a name/avatar. */
export const SEARCH_MEMBERS_BY_NAME_LEAN = gql`
  query SearchMembersByNameLean($q: String!, $qLower: String!, $limit: Int!) {
    members(
      where: {
        OR: [
          { firstName_CONTAINS: $q }
          { firstName_CONTAINS: $qLower }
          { lastName_CONTAINS: $q }
          { lastName_CONTAINS: $qLower }
          { firstName_STARTS_WITH: $q }
          { firstName_STARTS_WITH: $qLower }
          { lastName_STARTS_WITH: $q }
          { lastName_STARTS_WITH: $qLower }
        ]
      }
      limit: $limit
    ) {
      id
      firstName
      lastName
      email
      pictureUrl
      leadsBacenta { id }
      leadsGovernorship { id }
      leadsCouncil { id }
      leadsStream { id }
      leadsCampus { id }
      leadsOversight { id }
      leadsDenomination { id }
      isAdminForGovernorship { id }
      isAdminForCouncil { id }
      isAdminForStream { id }
      isAdminForCampus { id }
      isAdminForOversight { id }
      isAdminForDenomination { id }
    }
  }
`
