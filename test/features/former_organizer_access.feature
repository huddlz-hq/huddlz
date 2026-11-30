@async @database @conn @former_organizer_access
Feature: Organizer-only huddl details follow the current role
  As a group owner
  I want drafts and cancellation details to follow a person's current role
  So that someone I demote or remove stops seeing what only organizers see

  Scenario Outline: A former organizer cannot read a draft they created
    Given I created a draft huddl as an organizer of a private group
    And the owner has since <change>
    When I read the huddl I created through "<api>"
    Then the API does not reveal the huddl I created

    Examples:
      | change                    | api      |
      | made me a member          | JSON:API |
      | made me a member          | GraphQL  |
      | removed me from the group | JSON:API |
      | removed me from the group | GraphQL  |

  Scenario Outline: A former organizer without an RSVP cannot read a cancelled private huddl they created
    Given I created a huddl as an organizer of a private group
    And I withdrew my RSVP to the huddl I created
    And the owner cancelled the huddl I created because "The venue flooded"
    And the owner has since <change>
    When I read the huddl I created through "<api>"
    Then the API does not reveal the huddl I created

    Examples:
      | change                    | api      |
      | made me a member          | JSON:API |
      | made me a member          | GraphQL  |
      | removed me from the group | JSON:API |
      | removed me from the group | GraphQL  |

  Scenario Outline: A former organizer without an RSVP cannot read why a public huddl they created was cancelled
    Given I created a huddl as an organizer of a public group
    And I withdrew my RSVP to the huddl I created
    And the owner cancelled the huddl I created because "The venue flooded"
    And the owner has since made me a member
    When I read the huddl I created through "<api>"
    Then the API shows the huddl I created as cancelled without a reason

    Examples:
      | api      |
      | JSON:API |
      | GraphQL  |

  Scenario Outline: A former organizer who kept their RSVP still reads why the huddl was cancelled
    Given I created a huddl as an organizer of a private group
    And the owner cancelled the huddl I created because "The venue flooded"
    And the owner has since removed me from the group
    When I read the huddl I created through "<api>"
    Then the API shows the huddl I created as cancelled because "The venue flooded"

    Examples:
      | api      |
      | JSON:API |
      | GraphQL  |

  Scenario Outline: An organizer still reads a draft they created
    Given I created a draft huddl as an organizer of a private group
    When I read the huddl I created through "<api>"
    Then the API shows the huddl I created as a draft

    Examples:
      | api      |
      | JSON:API |
      | GraphQL  |

  Scenario Outline: A former owner who stays an organizer still reads a draft they created
    Given I created a draft huddl as the owner of a private group
    And I have since transferred the group to another organizer
    When I read the huddl I created through "<api>"
    Then the API shows the huddl I created as a draft

    Examples:
      | api      |
      | JSON:API |
      | GraphQL  |
