@async @database @conn @address_book_api
Feature: A group's address book is for the people who run the group
  As a group organizer
  I want the places I save to stay between the people who run my group
  So that an address only reaches the people who can see a huddl held there

  Scenario Outline: The people who run a group list its address book
    Given a "<visibility>" group with "Maple Street House" saved in its address book
    When "<viewer>" lists the group's address book through "<api>"
    Then the address book lists "Maple Street House"

    Examples:
      | visibility | viewer       | api      |
      | public     | the owner    | JSON:API |
      | public     | an organizer | GraphQL  |
      | private    | the owner    | GraphQL  |
      | private    | an organizer | JSON:API |

  Scenario Outline: Nobody else can list a group's address book
    Given a "<visibility>" group with "Maple Street House" saved in its address book
    When "<viewer>" lists the group's address book through "<api>"
    Then the address book lists nothing

    Examples:
      | visibility | viewer      | api      |
      | public     | a visitor   | JSON:API |
      | public     | a visitor   | GraphQL  |
      | public     | a nonmember | JSON:API |
      | public     | a member    | GraphQL  |
      | private    | a member    | JSON:API |
      | private    | a member    | GraphQL  |

  Scenario Outline: A member cannot change an address book location
    Given a "public" group with "Maple Street House" saved in its address book
    When "a member" renames that address book location to "Somewhere Else" through "<api>"
    Then the rename is refused
    And the owner sees that address book location named "Maple Street House"

    Examples:
      | api      |
      | JSON:API |
      | GraphQL  |

  Scenario Outline: The owner renames an address book location
    Given a "public" group with "Maple Street House" saved in its address book
    When "the owner" renames that address book location to "Somewhere Else" through "<api>"
    Then the owner sees that address book location named "Somewhere Else"

    Examples:
      | api      |
      | JSON:API |
      | GraphQL  |
